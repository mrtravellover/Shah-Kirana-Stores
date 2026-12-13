// Membership & role enforcement against the emulators.
// Run from vendor-ledger/:  firebase emulators:exec --only auth,firestore,functions "npm --prefix functions run test:int"
import { beforeAll, describe, expect, it } from "vitest";
import { adminDb, call, createUser, refresh, uniq, type TestUser } from "./helpers";

let owner: TestUser;
let father: TestUser;
let stranger: TestUser;
let ownerB: TestUser;
const bizA = uniq("bizA_");
const bizB = uniq("bizB_");

beforeAll(async () => {
  owner = await createUser("owner", { verified: true, name: "Son" });
  father = await createUser("father"); // starts unverified
  stranger = await createUser("stranger", { verified: true });
  ownerB = await createUser("ownerb", { verified: true });
});

describe("createBusiness", () => {
  it("rejects signed-out callers", async () => {
    const r = await call("createBusiness", null, { businessId: bizA, name: "A Traders" });
    expect(r.status).toBe("UNAUTHENTICATED");
  });

  it("rejects a bad name or id", async () => {
    expect((await call("createBusiness", owner, { businessId: bizA, name: "x" })).status).toBe("INVALID_ARGUMENT");
    expect((await call("createBusiness", owner, { businessId: "a/b", name: "Good Name" })).status).toBe(
      "INVALID_ARGUMENT",
    );
  });

  it("creates the business with the caller as owner, and is idempotent", async () => {
    const r1 = await call("createBusiness", owner, { businessId: bizA, name: "  A   Traders " });
    expect(r1.result).toEqual({ businessId: bizA, created: true });
    const r2 = await call("createBusiness", owner, { businessId: bizA, name: "A Traders" });
    expect(r2.result).toEqual({ businessId: bizA, created: false });

    const b = await adminDb().doc(`businesses/${bizA}`).get();
    expect(b.get("name")).toBe("A Traders");
    expect(b.get("financialYearStartMonth")).toBe(4);
    const m = await adminDb().doc(`businesses/${bizA}/members/${owner.uid}`).get();
    expect(m.get("role")).toBe("owner");
    expect(m.get("active")).toBe(true);
    expect(m.get("uid")).toBe(owner.uid);
    const audits = await adminDb().collection(`businesses/${bizA}/auditLogs`).where("action", "==", "business.create").get();
    expect(audits.size).toBe(1);
  });

  it("someone else cannot take an existing business id", async () => {
    const r = await call("createBusiness", stranger, { businessId: bizA, name: "Hijack" });
    expect(r.status).toBe("ALREADY_EXISTS");
  });

  it("second business for isolation tests", async () => {
    expect((await call("createBusiness", ownerB, { businessId: bizB, name: "B Traders" })).ok).toBe(true);
  });
});

describe("invites", () => {
  it("only the owner can invite", async () => {
    const r = await call("inviteMember", stranger, { businessId: bizA, email: "x@example.test", role: "viewer" });
    expect(r.status).toBe("PERMISSION_DENIED");
    const rB = await call("inviteMember", ownerB, { businessId: bizA, email: "x@example.test", role: "viewer" });
    expect(rB.status).toBe("PERMISSION_DENIED");
  });

  it("cannot invite someone as owner", async () => {
    const r = await call("inviteMember", owner, { businessId: bizA, email: father.email, role: "owner" });
    expect(r.status).toBe("INVALID_ARGUMENT");
  });

  it("owner invites father as entry operator; he sees it", async () => {
    const r = await call("inviteMember", owner, { businessId: bizA, email: father.email.toUpperCase(), role: "entry_operator" });
    expect(r.ok).toBe(true);
    const list = await call<{ invites: { businessId: string; businessName: string; role: string }[] }>(
      "listMyInvites",
      father,
    );
    expect(list.result?.invites).toEqual([{ businessId: bizA, businessName: "A Traders", role: "entry_operator" }]);
  });

  it("accepting needs a verified email", async () => {
    const r = await call("acceptInvite", father, { businessId: bizA });
    expect(r.status).toBe("FAILED_PRECONDITION");
  });

  it("a different person cannot accept the invite", async () => {
    const r = await call("acceptInvite", stranger, { businessId: bizA });
    expect(r.status).toBe("NOT_FOUND");
  });

  it("verified father joins with entry-operator defaults; retry is idempotent", async () => {
    const { adminAuth } = await import("./helpers");
    await adminAuth().updateUser(father.uid, { emailVerified: true });
    father = await refresh(father);
    const r = await call("acceptInvite", father, { businessId: bizA });
    expect(r.result).toEqual({ businessId: bizA, joined: true });
    expect((await call("acceptInvite", father, { businessId: bizA })).result).toEqual({ businessId: bizA, joined: false });

    const m = await adminDb().doc(`businesses/${bizA}/members/${father.uid}`).get();
    expect(m.get("role")).toBe("entry_operator");
    expect(m.get("permissions")).toEqual({
      canConfirmPayments: false,
      canRecordReturns: true,
      canRecordDiscounts: false,
      canQuickAddParty: true,
    });
    const inv = await call<{ invites: unknown[] }>("listMyInvites", father);
    expect(inv.result?.invites).toEqual([]);
  });

  it("cannot re-invite an existing member", async () => {
    const r = await call("inviteMember", owner, { businessId: bizA, email: father.email, role: "viewer" });
    expect(r.status).toBe("ALREADY_EXISTS");
  });

  it("owner can revoke a pending invite", async () => {
    const email = `${uniq("tmp")}@example.test`;
    await call("inviteMember", owner, { businessId: bizA, email, role: "viewer" });
    expect((await call("revokeInvite", owner, { businessId: bizA, email })).ok).toBe(true);
    expect((await call("revokeInvite", owner, { businessId: bizA, email })).status).toBe("NOT_FOUND");
  });
});

describe("entry operator cannot manage the business", () => {
  it("cannot invite, change permissions or disable anyone", async () => {
    expect((await call("inviteMember", father, { businessId: bizA, email: "y@example.test", role: "viewer" })).status).toBe(
      "PERMISSION_DENIED",
    );
    expect(
      (await call("setMemberPermissions", father, { businessId: bizA, uid: father.uid, permissions: { canConfirmPayments: true } }))
        .status,
    ).toBe("PERMISSION_DENIED");
    expect((await call("setMemberActive", father, { businessId: bizA, uid: owner.uid, active: false })).status).toBe(
      "PERMISSION_DENIED",
    );
  });
});

describe("permissions", () => {
  it("owner grants payment confirmation to father", async () => {
    const r = await call<{ permissions: Record<string, boolean> }>("setMemberPermissions", owner, {
      businessId: bizA,
      uid: father.uid,
      permissions: { canConfirmPayments: true },
    });
    expect(r.result?.permissions.canConfirmPayments).toBe(true);
    expect(r.result?.permissions.canRecordReturns).toBe(true);
  });

  it("rejects unknown keys and non-boolean values", async () => {
    const bad1 = await call("setMemberPermissions", owner, { businessId: bizA, uid: father.uid, permissions: { isAdmin: true } });
    expect(bad1.status).toBe("INVALID_ARGUMENT");
    const bad2 = await call("setMemberPermissions", owner, {
      businessId: bizA,
      uid: father.uid,
      permissions: { canConfirmPayments: "yes" },
    });
    expect(bad2.status).toBe("INVALID_ARGUMENT");
  });

  it("owner's own permissions cannot be edited", async () => {
    const r = await call("setMemberPermissions", owner, { businessId: bizA, uid: owner.uid, permissions: { canConfirmPayments: false } });
    expect(r.status).toBe("FAILED_PRECONDITION");
  });
});

describe("disable and re-enable", () => {
  it("owner cannot disable themself", async () => {
    const r = await call("setMemberActive", owner, { businessId: bizA, uid: owner.uid, active: false });
    expect(r.status).toBe("INVALID_ARGUMENT");
  });

  it("owner disables father; father is locked out of server actions", async () => {
    const r = await call("setMemberActive", owner, { businessId: bizA, uid: father.uid, active: false });
    expect(r.result).toEqual({ changed: true });
    const m = await adminDb().doc(`businesses/${bizA}/members/${father.uid}`).get();
    expect(m.get("active")).toBe(false);

    const again = await call("acceptInvite", father, { businessId: bizA });
    expect(again.status).toBe("PERMISSION_DENIED");
  });

  it("owner re-enables father", async () => {
    const r = await call("setMemberActive", owner, { businessId: bizA, uid: father.uid, active: true });
    expect(r.result).toEqual({ changed: true });
  });

  it("every change was audited", async () => {
    const logs = await adminDb().collection(`businesses/${bizA}/auditLogs`).get();
    const actions = logs.docs.map((d) => d.get("action")).sort();
    expect(actions).toEqual(
      [
        "business.create",
        "member.disable",
        "member.enable",
        "member.invite",
        "member.invite",
        "member.invite.revoke",
        "member.join",
        "member.permissions",
      ].sort(),
    );
  });
});
