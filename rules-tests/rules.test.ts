// Firestore Security Rules tests: on Spark the rules are the backend, so these are the
// "server" tests. Each scenario builds the same batch the app sends (app/lib/core/data/
// workspace_repository.dart) and also tries the ways it could be abused.
// Run from vendor-ledger/:  npm --prefix rules-tests test
import { readFileSync } from "node:fs";
import { afterAll, beforeAll, beforeEach, describe, expect, it } from "vitest";
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
  type RulesTestEnvironment,
} from "@firebase/rules-unit-testing";
import {
  collection,
  collectionGroup,
  deleteDoc,
  doc,
  getDoc,
  getDocs,
  query,
  serverTimestamp,
  setDoc,
  updateDoc,
  where,
  writeBatch,
  type Firestore,
} from "firebase/firestore";

let env: RulesTestEnvironment;

const OWNER_PERMS = { canConfirmPayments: true, canRecordReturns: true, canRecordDiscounts: true, canQuickAddParty: true };
const OPERATOR_PERMS = { canConfirmPayments: false, canRecordReturns: true, canRecordDiscounts: false, canQuickAddParty: true };
const VIEWER_PERMS = { canConfirmPayments: false, canRecordReturns: false, canRecordDiscounts: false, canQuickAddParty: false };

interface Person {
  uid: string;
  email: string;
  verified?: boolean;
  loginAgoSec?: number;
}
const owner: Person = { uid: "owner1", email: "son@example.test" };
const father: Person = { uid: "father1", email: "father@example.test" };
const stranger: Person = { uid: "stranger1", email: "stranger@example.test" };
const ownerB: Person = { uid: "ownerB", email: "b@example.test" };

function db(p: Person): Firestore {
  return env
    .authenticatedContext(p.uid, {
      email: p.email,
      email_verified: p.verified ?? true,
      auth_time: Math.floor(Date.now() / 1000) - (p.loginAgoSec ?? 10),
    })
    .firestore();
}

let n = 0;
const id = (p: string) => `${p}${Date.now().toString(36)}${(n++).toString(36)}`;

function audit(fs: Firestore, b: string, actor: string, action: string, entityType: string, entityId: string) {
  const auditId = id("audit");
  return {
    auditId,
    ref: doc(fs, `businesses/${b}/auditLogs/${auditId}`),
    data: { actorUid: actor, action, entityType, entityId, before: null, after: null, reason: null, createdAt: serverTimestamp() },
  };
}

/** Same batch as WorkspaceRepository.createBusiness. */
function createBusinessBatch(p: Person, b: string, name: string, opts: { skipAudit?: boolean; skipMember?: boolean } = {}) {
  const fs = db(p);
  const batch = writeBatch(fs);
  const a1 = audit(fs, b, p.uid, "business.create", "business", b);
  const a2 = audit(fs, b, p.uid, "member.join", "member", p.uid);
  batch.set(doc(fs, `businesses/${b}`), {
    name,
    currency: "INR",
    timezone: "Asia/Kolkata",
    financialYearStartMonth: 4,
    status: "active",
    createdAt: serverTimestamp(),
    createdBy: p.uid,
    lastAuditId: a1.auditId,
  });
  if (!opts.skipMember) {
    batch.set(doc(fs, `businesses/${b}/members/${p.uid}`), {
      uid: p.uid,
      businessId: b,
      businessName: name,
      role: "owner",
      active: true,
      permissions: OWNER_PERMS,
      email: p.email,
      displayName: "Son",
      invitedAt: null,
      invitedBy: null,
      joinedAt: serverTimestamp(),
      lastAuditId: a2.auditId,
    });
  }
  if (!opts.skipAudit) {
    batch.set(a1.ref, a1.data);
    batch.set(a2.ref, a2.data);
  }
  return batch.commit();
}

function inviteBatch(p: Person, b: string, email: string, role: string, extra: Record<string, unknown> = {}) {
  const fs = db(p);
  const batch = writeBatch(fs);
  const a = audit(fs, b, p.uid, "member.invite", "invite", email);
  batch.set(doc(fs, `businesses/${b}/invites/${email}`), {
    email,
    businessName: "A Traders",
    role,
    permissions: role === "viewer" ? VIEWER_PERMS : OPERATOR_PERMS,
    status: "pending",
    createdAt: serverTimestamp(),
    createdBy: p.uid,
    lastAuditId: a.auditId,
    ...extra,
  });
  batch.set(a.ref, a.data);
  return batch.commit();
}

/** Same batch as WorkspaceRepository.acceptInvite. Reads the invite like the app does. */
async function acceptBatch(p: Person, b: string, overrides: Record<string, unknown> = {}) {
  const fs = db(p);
  const inviteRef = doc(fs, `businesses/${b}/invites/${p.email}`);
  // Note: withSecurityRulesDisabled returns nothing, so capture the value in the closure.
  let inv: Record<string, any> | undefined;
  await env.withSecurityRulesDisabled(async (ctx) => {
    inv = (await getDoc(doc(ctx.firestore(), `businesses/${b}/invites/${p.email}`))).data();
  });
  const batch = writeBatch(fs);
  const a1 = audit(fs, b, p.uid, "member.join", "member", p.uid);
  const a2 = audit(fs, b, p.uid, "member.invite.accept", "invite", p.email);
  batch.set(doc(fs, `businesses/${b}/members/${p.uid}`), {
    uid: p.uid,
    businessId: b,
    businessName: inv?.businessName ?? "A Traders",
    role: inv?.role ?? "entry_operator",
    active: true,
    permissions: inv?.permissions ?? OPERATOR_PERMS,
    email: p.email,
    displayName: "Father",
    invitedAt: inv?.createdAt ?? null,
    invitedBy: inv?.createdBy ?? null,
    joinedAt: serverTimestamp(),
    lastAuditId: a1.auditId,
    ...overrides,
  });
  batch.update(inviteRef, { status: "accepted", acceptedBy: p.uid, acceptedAt: serverTimestamp(), lastAuditId: a2.auditId });
  batch.set(a1.ref, a1.data);
  batch.set(a2.ref, a2.data);
  return batch.commit();
}

function memberChangeBatch(p: Person, b: string, targetUid: string, change: Record<string, unknown>) {
  const fs = db(p);
  const batch = writeBatch(fs);
  const a = audit(fs, b, p.uid, "member.change", "member", targetUid);
  batch.update(doc(fs, `businesses/${b}/members/${targetUid}`), {
    ...change,
    changedAt: serverTimestamp(),
    changedBy: p.uid,
    lastAuditId: a.auditId,
  });
  batch.set(a.ref, a.data);
  return batch.commit();
}

beforeAll(async () => {
  env = await initializeTestEnvironment({
    projectId: "demo-vendor-ledger",
    firestore: {
      rules: readFileSync(new URL("../firestore.rules", import.meta.url), "utf8"),
      host: "127.0.0.1",
      port: 8080,
    },
  });
});

afterAll(async () => {
  await env.cleanup();
});

describe("creating a business", () => {
  beforeEach(async () => env.clearFirestore());

  it("works for a verified user, who becomes owner", async () => {
    await assertSucceeds(createBusinessBatch(owner, "bizA", "A Traders"));
    const m = await getDoc(doc(db(owner), "businesses/bizA/members/owner1"));
    expect(m.data()?.role).toBe("owner");
  });
  it("is refused when signed out", async () => {
    const fs = env.unauthenticatedContext().firestore();
    await assertFails(setDoc(doc(fs, "businesses/x"), { name: "X" }));
  });
  it("is refused with an unverified email", async () => {
    await assertFails(createBusinessBatch({ ...owner, verified: false }, "bizA", "A Traders"));
  });
  it("is refused without the audit entry", async () => {
    await assertFails(createBusinessBatch(owner, "bizA", "A Traders", { skipAudit: true }));
  });
  it("is refused without the owner membership", async () => {
    await assertFails(createBusinessBatch(owner, "bizA", "A Traders", { skipMember: true }));
  });
  it("is refused for a too-short or untrimmed name", async () => {
    await assertFails(createBusinessBatch(owner, "bizA", "x"));
    await assertFails(createBusinessBatch(owner, "bizA", " A Traders"));
  });
  it("a retry cannot overwrite the existing business (idempotent)", async () => {
    await assertSucceeds(createBusinessBatch(owner, "bizA", "A Traders"));
    await assertFails(createBusinessBatch(owner, "bizA", "A Traders"));
  });
  it("nobody can make themselves owner of an existing business", async () => {
    await assertSucceeds(createBusinessBatch(owner, "bizA", "A Traders"));
    await assertFails(createBusinessBatch(stranger, "bizA", "A Traders"));
  });
  it("a business can never be deleted", async () => {
    await assertSucceeds(createBusinessBatch(owner, "bizA", "A Traders"));
    await assertFails(deleteDoc(doc(db(owner), "businesses/bizA")));
  });
});

describe("full membership story", () => {
  // These tests run in order and build on each other (like the old server tests).
  beforeAll(async () => {
    await env.clearFirestore();
    await createBusinessBatch(owner, "bizA", "A Traders");
    await createBusinessBatch(ownerB, "bizB", "B Traders");
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), "businesses/bizA/bills/bill1"), { partyId: "p1", originalAmountPaise: 5000000 });
      await setDoc(doc(ctx.firestore(), "businesses/bizA/parties/p1/private/bank"), { ifsc: "TEST0000001" });
    });
  });

  it("only the owner can invite", async () => {
    await assertFails(inviteBatch(stranger, "bizA", "x@example.test", "viewer"));
    await assertFails(inviteBatch(ownerB, "bizA", "x@example.test", "viewer"));
  });
  it("cannot invite as owner, with a mixed-case id, or invite yourself", async () => {
    await assertFails(inviteBatch(owner, "bizA", father.email, "owner"));
    await assertFails(inviteBatch(owner, "bizA", "Father@Example.test", "entry_operator"));
    await assertFails(inviteBatch(owner, "bizA", owner.email, "viewer"));
  });
  it("cannot sneak extra permissions into a viewer invite", async () => {
    await assertFails(
      inviteBatch(owner, "bizA", "v@example.test", "viewer", { permissions: { ...VIEWER_PERMS, isAdmin: true } }),
    );
  });
  it("owner invites father as entry operator", async () => {
    await assertSucceeds(inviteBatch(owner, "bizA", father.email, "entry_operator"));
  });
  it("father can see his invitation; others cannot", async () => {
    await assertSucceeds(getDocs(query(collectionGroup(db(father), "invites"), where("email", "==", father.email))));
    await assertFails(getDocs(query(collectionGroup(db(stranger), "invites"), where("email", "==", father.email))));
    await assertFails(getDoc(doc(db(stranger), `businesses/bizA/invites/${father.email}`)));
  });
  it("accepting needs a verified email", async () => {
    await assertFails(acceptBatch({ ...father, verified: false }, "bizA"));
  });
  it("someone else cannot accept father's invite", async () => {
    await assertFails(acceptBatch(stranger, "bizA"));
  });
  it("father cannot upgrade himself while accepting", async () => {
    await assertFails(acceptBatch(father, "bizA", { role: "owner" }));
    await assertFails(acceptBatch(father, "bizA", { permissions: OWNER_PERMS }));
  });
  it("father joins with exactly the invited role and permissions", async () => {
    await assertSucceeds(acceptBatch(father, "bizA"));
    const m = await getDoc(doc(db(owner), `businesses/bizA/members/${father.uid}`));
    expect(m.data()?.role).toBe("entry_operator");
    expect(m.data()?.permissions).toEqual(OPERATOR_PERMS);
  });
  it("accepting twice is refused (no duplicate membership)", async () => {
    await assertFails(acceptBatch(father, "bizA"));
  });
  it("an accepted invite cannot be re-issued", async () => {
    await assertFails(inviteBatch(owner, "bizA", father.email, "viewer"));
  });

  it("father can read ledger data, but not audit logs, invites or bank details", async () => {
    await assertSucceeds(getDoc(doc(db(father), "businesses/bizA/bills/bill1")));
    let auditPath = "";
    await env.withSecurityRulesDisabled(async (ctx) => {
      auditPath = (await getDocs(query(collectionGroup(ctx.firestore(), "auditLogs")))).docs[0].ref.path;
    });
    await assertFails(getDoc(doc(db(father), auditPath)));
    await assertSucceeds(getDoc(doc(db(owner), auditPath)));
    // He may read his own invitation, but not list everyone's.
    await assertSucceeds(getDoc(doc(db(father), `businesses/bizA/invites/${father.email}`)));
    await assertFails(getDocs(collection(db(father), "businesses/bizA/invites")));
    await assertFails(getDoc(doc(db(father), "businesses/bizA/parties/p1/private/bank")));
    await assertSucceeds(getDoc(doc(db(owner), "businesses/bizA/parties/p1/private/bank")));
  });
  it("another business's owner cannot read bizA", async () => {
    await assertFails(getDoc(doc(db(ownerB), "businesses/bizA/bills/bill1")));
    await assertFails(getDoc(doc(db(ownerB), "businesses/bizA")));
  });

  it("father cannot invite, change permissions, or switch anyone off", async () => {
    await assertFails(inviteBatch(father, "bizA", "y@example.test", "viewer"));
    await assertFails(memberChangeBatch(father, "bizA", father.uid, { permissions: { ...OPERATOR_PERMS, canConfirmPayments: true } }));
    await assertFails(memberChangeBatch(father, "bizA", owner.uid, { active: false }));
  });
  it("owner grants payment confirmation to father", async () => {
    await assertSucceeds(
      memberChangeBatch(owner, "bizA", father.uid, { permissions: { ...OPERATOR_PERMS, canConfirmPayments: true } }),
    );
  });
  it("permission changes must be well-formed", async () => {
    await assertFails(memberChangeBatch(owner, "bizA", father.uid, { permissions: { ...OPERATOR_PERMS, isAdmin: true } }));
    await assertFails(memberChangeBatch(owner, "bizA", father.uid, { permissions: { ...OPERATOR_PERMS, canConfirmPayments: "yes" } }));
    await assertFails(memberChangeBatch(owner, "bizA", father.uid, { role: "owner" }));
  });
  it("changes without an audit entry are refused", async () => {
    await assertFails(
      updateDoc(doc(db(owner), `businesses/bizA/members/${father.uid}`), {
        permissions: OPERATOR_PERMS,
        changedAt: serverTimestamp(),
        changedBy: owner.uid,
        lastAuditId: "does-not-exist",
      }),
    );
  });
  it("owner's own record cannot be changed", async () => {
    await assertFails(memberChangeBatch(owner, "bizA", owner.uid, { active: false }));
  });

  it("switching father off needs a recent password entry", async () => {
    await assertFails(memberChangeBatch({ ...owner, loginAgoSec: 600 }, "bizA", father.uid, { active: false }));
    await assertSucceeds(memberChangeBatch(owner, "bizA", father.uid, { active: false }));
  });
  it("a switched-off father can no longer read or write anything", async () => {
    await assertFails(getDoc(doc(db(father), "businesses/bizA/bills/bill1")));
    await assertFails(getDoc(doc(db(father), "businesses/bizA")));
    await assertSucceeds(getDocs(query(collectionGroup(db(father), "members"), where("uid", "==", father.uid))));
    const fs = db(father);
    const a = audit(fs, "bizA", father.uid, "x", "x", "x");
    await assertFails(setDoc(a.ref, a.data));
  });
  it("switching back on does not need a fresh password", async () => {
    await assertSucceeds(memberChangeBatch({ ...owner, loginAgoSec: 600 }, "bizA", father.uid, { active: true }));
    await assertSucceeds(getDoc(doc(db(father), "businesses/bizA/bills/bill1")));
  });

  it("owner can cancel a pending invite, once; and re-invite later", async () => {
    const email = "tmp@example.test";
    await assertSucceeds(inviteBatch(owner, "bizA", email, "viewer"));
    const revoke = (p: Person) => {
      const fs = db(p);
      const batch = writeBatch(fs);
      const a = audit(fs, "bizA", p.uid, "member.invite.revoke", "invite", email);
      batch.update(doc(fs, `businesses/bizA/invites/${email}`), {
        status: "revoked",
        revokedAt: serverTimestamp(),
        revokedBy: p.uid,
        lastAuditId: a.auditId,
      });
      batch.set(a.ref, a.data);
      return batch.commit();
    };
    await assertFails(revoke(father));
    await assertSucceeds(revoke(owner));
    await assertFails(revoke(owner));
    await assertSucceeds(inviteBatch(owner, "bizA", email, "viewer"));
  });

  it("audit entries are append-only and cannot be forged", async () => {
    const fs = db(owner);
    const a = audit(fs, "bizA", father.uid, "fake", "member", "x"); // wrong actor
    await assertFails(setDoc(a.ref, a.data));
    const good = audit(fs, "bizA", owner.uid, "note", "member", "x");
    await assertSucceeds(setDoc(good.ref, good.data));
    await assertFails(updateDoc(good.ref, { action: "changed" }));
    await assertFails(deleteDoc(good.ref));
    const outsider = audit(db(stranger), "bizA", stranger.uid, "x", "x", "x");
    await assertFails(setDoc(outsider.ref, outsider.data));
  });

  it("members are never deleted", async () => {
    await assertFails(deleteDoc(doc(db(owner), `businesses/bizA/members/${father.uid}`)));
  });
});

// ---------- parties (same batches as app/lib/core/data/party_repository.dart) ----------

interface PartyInput {
  name: string;
  city?: string;
  gstin?: string;
  bank?: { accountNumber: string; ifsc: string; bankName: string; accountHolder?: string };
}

function partyFields(p: PartyInput) {
  return {
    name: p.name,
    nameKey: p.name.toLowerCase(),
    city: p.city ?? "",
    gstin: p.gstin ?? "",
    phone: "",
    notes: "",
    active: true,
  };
}

/** Adds several parties (optionally with bank details) in ONE batch, one audit entry per party. */
function addPartiesBatch(who: Person, b: string, parties: (PartyInput & { id: string })[], extra: Record<string, unknown> = {}) {
  const fs = db(who);
  const batch = writeBatch(fs);
  for (const p of parties) {
    const a = audit(fs, b, who.uid, "party.create", "party", p.id);
    batch.set(doc(fs, `businesses/${b}/parties/${p.id}`), {
      ...partyFields(p),
      outstandingPaise: 0,
      openBillCount: 0,
      createdAt: serverTimestamp(),
      createdBy: who.uid,
      updatedAt: serverTimestamp(),
      updatedBy: who.uid,
      lastAuditId: a.auditId,
      ...extra,
    });
    if (p.bank) {
      batch.set(doc(fs, `businesses/${b}/parties/${p.id}/private/bank`), {
        accountHolder: "",
        ...p.bank,
        updatedAt: serverTimestamp(),
        updatedBy: who.uid,
        lastAuditId: a.auditId,
      });
    }
    batch.set(a.ref, a.data);
  }
  return batch.commit();
}

function editPartyBatch(who: Person, b: string, id: string, change: Record<string, unknown>, bank?: Record<string, unknown>) {
  const fs = db(who);
  const batch = writeBatch(fs);
  const a = audit(fs, b, who.uid, "party.update", "party", id);
  batch.update(doc(fs, `businesses/${b}/parties/${id}`), {
    ...change,
    updatedAt: serverTimestamp(),
    updatedBy: who.uid,
    lastAuditId: a.auditId,
  });
  if (bank) {
    batch.set(doc(fs, `businesses/${b}/parties/${id}/private/bank`), {
      accountHolder: "",
      ...bank,
      updatedAt: serverTimestamp(),
      updatedBy: who.uid,
      lastAuditId: a.auditId,
    });
  }
  batch.set(a.ref, a.data);
  return batch.commit();
}

describe("parties", () => {
  const viewer: Person = { uid: "viewer1", email: "viewer@example.test" };
  const BANK = { accountNumber: "36547218986", ifsc: "SBIN0000396", bankName: "SBI" };

  beforeAll(async () => {
    await env.clearFirestore();
    await createBusinessBatch(owner, "bizA", "A Traders");
    await createBusinessBatch(ownerB, "bizB", "B Traders");
    await inviteBatch(owner, "bizA", father.email, "entry_operator");
    await acceptBatch(father, "bizA");
    await inviteBatch(owner, "bizA", viewer.email, "viewer");
    await acceptBatch(viewer, "bizA");
  });

  it("owner adds a party with bank details", async () => {
    await assertSucceeds(addPartiesBatch(owner, "bizA", [
      { id: "party0001", name: "AGRAWAL STORES", city: "RATLAM", gstin: "23AWRPA6001C2Z7", bank: BANK },
    ]));
  });
  it("owner imports 15 parties (with bank details) in one batch", async () => {
    const list = Array.from({ length: 15 }, (_, i) => ({
      id: `imp${String(i).padStart(6, "0")}`,
      name: `IMPORTED PARTY ${i}`,
      bank: BANK,
    }));
    await assertSucceeds(addPartiesBatch(owner, "bizA", list));
  });
  it("father can add a party (has 'Can add new parties'), without bank details", async () => {
    await assertSucceeds(addPartiesBatch(father, "bizA", [{ id: "party0002", name: "AMIT AGENCIES" }]));
    await assertFails(addPartiesBatch(father, "bizA", [{ id: "party0003", name: "X TRADERS", bank: BANK }]));
  });
  it("a viewer and an outsider cannot add parties", async () => {
    await assertFails(addPartiesBatch(viewer, "bizA", [{ id: "party0004", name: "VIEW ONLY" }]));
    await assertFails(addPartiesBatch(ownerB, "bizA", [{ id: "party0005", name: "OUTSIDER" }]));
  });
  it("bad data is refused", async () => {
    await assertFails(addPartiesBatch(owner, "bizA", [{ id: "party0006", name: "X" }])); // too short
    await assertFails(addPartiesBatch(owner, "bizA", [{ id: "party0007", name: "BAD GST", gstin: "12345" }]));
    await assertFails(addPartiesBatch(owner, "bizA", [{ id: "party0008", name: "BAD IFSC", bank: { ...BANK, ifsc: "SBI123" } }]));
    await assertFails(addPartiesBatch(owner, "bizA", [{ id: "party0009", name: "BAD ACCOUNT", bank: { ...BANK, accountNumber: "12AB" } }]));
    await assertFails(addPartiesBatch(owner, "bizA", [{ id: "party0010", name: "FAKE DUES" }], { outstandingPaise: 500 }));
  });
  it("adding without an audit entry is refused", async () => {
    await assertFails(
      setDoc(doc(db(owner), "businesses/bizA/parties/party0011"), {
        ...partyFields({ name: "NO AUDIT" }),
        outstandingPaise: 0,
        openBillCount: 0,
        createdAt: serverTimestamp(),
        createdBy: owner.uid,
        updatedAt: serverTimestamp(),
        updatedBy: owner.uid,
        lastAuditId: "missing",
      }),
    );
  });
  it("everyone in the business sees parties; only the owner sees bank details", async () => {
    await assertSucceeds(getDoc(doc(db(father), "businesses/bizA/parties/party0001")));
    await assertSucceeds(getDoc(doc(db(viewer), "businesses/bizA/parties/party0001")));
    await assertFails(getDoc(doc(db(father), "businesses/bizA/parties/party0001/private/bank")));
    await assertFails(getDoc(doc(db(viewer), "businesses/bizA/parties/party0001/private/bank")));
    await assertSucceeds(getDoc(doc(db(owner), "businesses/bizA/parties/party0001/private/bank")));
    await assertFails(getDoc(doc(db(ownerB), "businesses/bizA/parties/party0001")));
  });
  it("owner edits details and bank details", async () => {
    await assertSucceeds(
      editPartyBatch(owner, "bizA", "party0001", { ...partyFields({ name: "AGRAWAL STORES", city: "RATLAM (MP)" }) }, {
        ...BANK,
        accountNumber: "11112222333",
      }),
    );
  });
  it("owner switches a party off and on (never deletes)", async () => {
    await assertSucceeds(editPartyBatch(owner, "bizA", "party0002", { active: false }));
    await assertSucceeds(editPartyBatch(owner, "bizA", "party0002", { active: true }));
    await assertFails(deleteDoc(doc(db(owner), "businesses/bizA/parties/party0002")));
  });
  it("father cannot edit or switch off parties, or change dues", async () => {
    await assertFails(editPartyBatch(father, "bizA", "party0001", { city: "INDORE" }));
    await assertFails(editPartyBatch(father, "bizA", "party0001", { active: false }));
    await assertFails(editPartyBatch(owner, "bizA", "party0001", { outstandingPaise: 100 }));
  });
  it("name key must match the name (keeps search and duplicate checks honest)", async () => {
    await assertFails(editPartyBatch(owner, "bizA", "party0001", { name: "NEW NAME", nameKey: "old name" }));
  });
});

describe("profiles and closed collections", () => {
  it("users manage only their own profile", async () => {
    const ok = { displayName: "Father", email: father.email, updatedAt: serverTimestamp() };
    await assertSucceeds(setDoc(doc(db(father), `users/${father.uid}`), ok));
    await assertFails(setDoc(doc(db(owner), `users/${father.uid}`), ok));
    await assertFails(setDoc(doc(db(father), `users/${father.uid}`), { ...ok, email: "other@example.test" }));
    await assertFails(getDoc(doc(db(owner), `users/${father.uid}`)));
  });
  it("financial collections stay closed to direct writes until their milestone", async () => {
    for (const path of [
      "businesses/bizA/bills/new1",
      "businesses/bizA/payments/x",
      "businesses/bizA/paymentAllocations/x",
      "businesses/bizA/ledgerEntries/x",
      "businesses/bizA/parties/p2",
    ]) {
      await assertFails(setDoc(doc(db(owner), path), { originalAmountPaise: 1 }));
    }
  });
  it("unknown collections are not readable", async () => {
    await assertFails(getDoc(doc(db(owner), "businesses/bizA/secrets/x")));
  });
});
