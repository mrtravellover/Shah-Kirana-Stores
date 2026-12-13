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

// ---------- bills (same batches as app/lib/features/bills/bill_repository.dart) ----------

interface BillRow {
  id: string;
  partyId: string;
  billNumber?: string;
  amount: unknown; // paise; unknown so tests can send bad values
  date?: string;
  fy?: string;
  description?: string;
  dupAck?: boolean;
  dupReason?: string;
  replacesBillId?: string | null;
  extra?: Record<string, unknown>;
}

function fyOf(date: string) {
  const y = Number(date.slice(0, 4));
  const m = Number(date.slice(5, 7));
  const start = m >= 4 ? y : y - 1;
  return `${start}-${String((start + 1) % 100).padStart(2, "0")}`;
}

function billData(who: Person, r: BillRow, entryBatchId: string, auditId: string) {
  const date = r.date ?? "2026-12-13";
  const billNumber = r.billNumber ?? "";
  return {
    partyId: r.partyId,
    billNumber,
    billNumberKey: billNumber.toUpperCase(),
    description: r.description ?? "",
    billDate: date,
    fy: r.fy ?? fyOf(date),
    originalAmountPaise: r.amount,
    kind: "purchase",
    entryBatchId,
    source: "manual",
    duplicateWarningAcknowledged: r.dupAck ?? false,
    duplicateReason: r.dupReason ?? "",
    returnedPaise: 0,
    discountedPaise: 0,
    creditedPaise: 0,
    paidPaise: 0,
    remainingPaise: r.amount,
    status: "open",
    replacesBillId: r.replacesBillId ?? null,
    createdAt: serverTimestamp(),
    createdBy: who.uid,
    lastAuditId: auditId,
    ...r.extra,
  };
}

/** Adds one entry chunk (entry batch + its bills + one audit) to [batch]. */
function addChunk(fs: Firestore, batch: ReturnType<typeof writeBatch>, who: Person, b: string, entryBatchId: string, rows: BillRow[], opts: { skipBatchDoc?: boolean; skipAudit?: boolean } = {}) {
  const a = audit(fs, b, who.uid, "bill.create", "entryBatch", entryBatchId);
  if (!opts.skipBatchDoc) {
    batch.set(doc(fs, `businesses/${b}/entryBatches/${entryBatchId}`), {
      entryDate: "2026-12-13",
      note: "",
      rowCount: rows.length,
      totalAmountPaise: rows.reduce((s, r) => s + (typeof r.amount === "number" ? r.amount : 0), 0) || 1,
      draftId: "draft1",
      chunkIndex: 0,
      chunkCount: 1,
      status: "committed",
      createdAt: serverTimestamp(),
      createdBy: who.uid,
      lastAuditId: a.auditId,
    });
  }
  for (const r of rows) batch.set(doc(fs, `businesses/${b}/bills/${r.id}`), billData(who, r, entryBatchId, a.auditId));
  if (!opts.skipAudit) batch.set(a.ref, a.data);
}

function saveChunk(who: Person, b: string, entryBatchId: string, rows: BillRow[], opts: { skipBatchDoc?: boolean; skipAudit?: boolean } = {}) {
  const fs = db(who);
  const batch = writeBatch(fs);
  addChunk(fs, batch, who, b, entryBatchId, rows, opts);
  return batch.commit();
}

function reverseBatch(who: Person, b: string, billId: string, reason: string, extra: Record<string, unknown> = {}) {
  const fs = db(who);
  const batch = writeBatch(fs);
  const a = audit(fs, b, who.uid, "bill.reverse", "bill", billId);
  batch.update(doc(fs, `businesses/${b}/bills/${billId}`), {
    status: "reversed",
    reversedAt: serverTimestamp(),
    reversedBy: who.uid,
    reversalReason: reason,
    lastAuditId: a.auditId,
    ...extra,
  });
  batch.set(a.ref, a.data);
  return batch.commit();
}

/** Correct = reverse the old bill + save a replacement in its own entry batch, linked both ways. */
function correctBatch(who: Person, b: string, oldId: string, replacement: BillRow, opts: { linkBack?: boolean } = {}) {
  const fs = db(who);
  const batch = writeBatch(fs);
  const a = audit(fs, b, who.uid, "bill.correct", "bill", oldId);
  batch.update(doc(fs, `businesses/${b}/bills/${oldId}`), {
    status: "reversed",
    reversedAt: serverTimestamp(),
    reversedBy: who.uid,
    reversalReason: "Corrected: wrong amount",
    ...(opts.linkBack === false ? {} : { replacedByBillId: replacement.id }),
    lastAuditId: a.auditId,
  });
  batch.set(a.ref, a.data);
  addChunk(fs, batch, who, b, id("eb"), [{ ...replacement, replacesBillId: oldId }]);
  return batch.commit();
}

async function countBills(b: string) {
  let count = 0;
  await env.withSecurityRulesDisabled(async (ctx) => {
    count = (await getDocs(collection(ctx.firestore(), `businesses/${b}/bills`))).size;
  });
  return count;
}

describe("bills", () => {
  const viewer: Person = { uid: "viewer2", email: "viewer2@example.test" };
  const P = Array.from({ length: 16 }, (_, i) => `party${String(i).padStart(4, "0")}`);

  beforeAll(async () => {
    await env.clearFirestore();
    await createBusinessBatch(owner, "bizA", "A Traders");
    await createBusinessBatch(ownerB, "bizB", "B Traders");
    await inviteBatch(owner, "bizA", father.email, "entry_operator");
    await acceptBatch(father, "bizA");
    await inviteBatch(owner, "bizA", viewer.email, "viewer");
    await acceptBatch(viewer, "bizA");
    await addPartiesBatch(owner, "bizA", P.slice(0, 8).map((p, i) => ({ id: p, name: `PARTY ${i}` })));
    await addPartiesBatch(owner, "bizA", P.slice(8).map((p, i) => ({ id: p, name: `PARTY ${i + 8}` })));
    await addPartiesBatch(owner, "bizA", [{ id: "partyOff", name: "SWITCHED OFF" }]);
    await editPartyBatch(owner, "bizA", "partyOff", { active: false });
  });

  it("Scenario G: 30 rows over 15 parties save once; a retry creates nothing more", async () => {
    const rows: BillRow[] = Array.from({ length: 30 }, (_, i) => ({
      id: `g${String(i).padStart(3, "0")}`,
      partyId: P[i % 15],
      billNumber: `${100 + i}`,
      amount: 1000_00 + i,
    }));
    await assertSucceeds(saveChunk(father, "bizA", "ebG", rows));
    expect(await countBills("bizA")).toBe(30);
    // Same ids again (lost reply, retry): refused, still 30 bills.
    await assertFails(saveChunk(father, "bizA", "ebG", rows));
    expect(await countBills("bizA")).toBe(30);
  });

  it("zero, negative, decimal, missing and too-large amounts are refused", async () => {
    for (const amount of [0, -100, 10.5, null, "500", 100000000000001]) {
      await assertFails(saveChunk(owner, "bizA", id("eb"), [{ id: id("b"), partyId: P[0], amount }]));
    }
  });

  it("wrong date, wrong financial year, unknown or switched-off party are refused", async () => {
    await assertFails(saveChunk(owner, "bizA", id("eb"), [{ id: id("b"), partyId: P[0], amount: 100, date: "2026-13-01" }]));
    await assertFails(saveChunk(owner, "bizA", id("eb"), [{ id: id("b"), partyId: P[0], amount: 100, date: "2026-12-01x", fy: "2026-27" }]));
    await assertFails(saveChunk(owner, "bizA", id("eb"), [{ id: id("b"), partyId: P[0], amount: 100, date: "2027-03-31", fy: "2027-28" }]));
    await assertSucceeds(saveChunk(owner, "bizA", id("eb"), [{ id: id("b"), partyId: P[0], amount: 100, date: "2027-03-31", fy: "2026-27" }]));
    await assertSucceeds(saveChunk(owner, "bizA", id("eb"), [{ id: id("b"), partyId: P[0], amount: 100, date: "2027-04-01", fy: "2027-28" }]));
    await assertFails(saveChunk(owner, "bizA", id("eb"), [{ id: id("b"), partyId: "nope", amount: 100 }]));
    await assertFails(saveChunk(owner, "bizA", id("eb"), [{ id: id("b"), partyId: "partyOff", amount: 100 }]));
  });

  it("a bill cannot claim payments, a different status or a mismatched key", async () => {
    await assertFails(saveChunk(owner, "bizA", id("eb"), [{ id: id("b"), partyId: P[0], amount: 100, extra: { paidPaise: 100, remainingPaise: 0 } }]));
    await assertFails(saveChunk(owner, "bizA", id("eb"), [{ id: id("b"), partyId: P[0], amount: 100, extra: { status: "settled" } }]));
    await assertFails(saveChunk(owner, "bizA", id("eb"), [{ id: id("b"), partyId: P[0], amount: 100, billNumber: "a1", extra: { billNumberKey: "X" } }]));
    await assertFails(saveChunk(owner, "bizA", id("eb"), [{ id: id("b"), partyId: P[0], amount: 100, extra: { createdBy: father.uid } }]));
  });

  it("a duplicate needs a reason", async () => {
    await assertFails(saveChunk(owner, "bizA", id("eb"), [{ id: id("b"), partyId: P[0], amount: 100, billNumber: "100", dupAck: true, dupReason: "" }]));
    await assertSucceeds(saveChunk(owner, "bizA", id("eb"), [{ id: id("b"), partyId: P[0], amount: 100, billNumber: "100", dupAck: true, dupReason: "Two bills, same number" }]));
  });

  it("bills must come with their entry batch and its audit entry", async () => {
    await assertFails(saveChunk(owner, "bizA", id("eb"), [{ id: id("b"), partyId: P[0], amount: 100 }], { skipBatchDoc: true }));
    await assertFails(saveChunk(owner, "bizA", id("eb"), [{ id: id("b"), partyId: P[0], amount: 100 }], { skipAudit: true }));
  });

  it("view-only members and outsiders cannot enter bills; members can read them", async () => {
    await assertFails(saveChunk(viewer, "bizA", id("eb"), [{ id: id("b"), partyId: P[0], amount: 100 }]));
    await assertFails(saveChunk(ownerB, "bizA", id("eb"), [{ id: id("b"), partyId: P[0], amount: 100 }]));
    await assertSucceeds(getDoc(doc(db(viewer), "businesses/bizA/bills/g000")));
    await assertFails(getDoc(doc(db(ownerB), "businesses/bizA/bills/g000")));
  });

  it("reverse: needs a reason; father only his own bills; owner any; never twice; never delete", async () => {
    await assertFails(reverseBatch(father, "bizA", "g001", "no")); // reason too short
    await assertSucceeds(reverseBatch(father, "bizA", "g001", "Entered twice"));
    await assertFails(reverseBatch(father, "bizA", "g001", "Entered twice")); // already reversed

    const ownersBill = id("b");
    await assertSucceeds(saveChunk(owner, "bizA", id("eb"), [{ id: ownersBill, partyId: P[1], amount: 500 }]));
    await assertFails(reverseBatch(father, "bizA", ownersBill, "Not mine to reverse"));
    await assertFails(reverseBatch(viewer, "bizA", "g002", "Viewer tries"));
    await assertSucceeds(reverseBatch(owner, "bizA", "g002", "Wrong party"));

    await assertFails(deleteDoc(doc(db(owner), "businesses/bizA/bills/g003")));
    await assertFails(reverseBatch(owner, "bizA", "g003", "Sneaky change", { originalAmountPaise: 1 }));
    await assertFails(updateDoc(doc(db(owner), "businesses/bizA/bills/g003"), { description: "edited" }));
  });

  it("correct: old bill reversed and replacement saved together, linked both ways", async () => {
    const newId = id("b");
    await assertSucceeds(correctBatch(owner, "bizA", "g004", { id: newId, partyId: P[4], amount: 2000_00, billNumber: "104" }));
    let old: Record<string, any> | undefined;
    await env.withSecurityRulesDisabled(async (ctx) => {
      old = (await getDoc(doc(ctx.firestore(), "businesses/bizA/bills/g004"))).data();
    });
    expect(old?.status).toBe("reversed");
    expect(old?.replacedByBillId).toBe(newId);
    // A replacement that the old bill does not point back to is refused.
    await assertFails(correctBatch(owner, "bizA", "g005", { id: id("b"), partyId: P[5], amount: 100 }, { linkBack: false }));
    // Father may correct his own bill.
    await assertSucceeds(correctBatch(father, "bizA", "g006", { id: id("b"), partyId: P[6], amount: 100 }));
  });
});

// ---------- M3: returns and credits ----------
type Kind = "return" | "credit";
const COLL: Record<Kind, string> = { return: "purchaseReturns", credit: "credits" };
const FIELD: Record<Kind, string> = { return: "returnedPaise", credit: "creditedPaise" };

async function billNow(b: string, billId: string) {
  let data: Record<string, any> = {};
  await env.withSecurityRulesDisabled(async (ctx) => {
    data = (await getDoc(doc(ctx.firestore(), `businesses/${b}/bills/${billId}`))).data() ?? {};
  });
  return data;
}

function statusFor(remaining: number, original: number) {
  return remaining === 0 ? "settled" : remaining === original ? "open" : "partial";
}

interface AdjOpts {
  amount?: unknown;
  date?: string;
  note?: string;
  partyId?: string;
  billDelta?: number; // overrides the bill-side change (to test mismatches)
  skipBill?: boolean;
  skipEvent?: boolean;
  skipAudit?: boolean;
  billExtra?: Record<string, unknown>;
}

/** Same batch as AdjustmentRepository.record: event + bill totals + audit. */
async function recordAdj(who: Person, b: string, kind: Kind, billId: string, evId: string, o: AdjOpts = {}) {
  const bill = await billNow(b, billId);
  const amount = o.amount ?? 100;
  const date = o.date ?? "2026-12-13";
  const fs = db(who);
  const batch = writeBatch(fs);
  const a = audit(fs, b, who.uid, `${kind}.record`, kind, evId);
  if (!o.skipEvent) {
    batch.set(doc(fs, `businesses/${b}/${COLL[kind]}/${evId}`), {
      partyId: o.partyId ?? bill.partyId,
      billId,
      date,
      fy: fyOf(date),
      amountPaise: amount,
      note: o.note ?? "2 boxes damaged",
      referenceNumber: "",
      status: "posted",
      createdAt: serverTimestamp(),
      createdBy: who.uid,
      lastAuditId: a.auditId,
    });
  }
  if (!o.skipBill) {
    const delta = o.billDelta ?? (typeof amount === "number" ? amount : 0);
    const field = FIELD[kind];
    const next = { ...bill, [field]: (bill[field] ?? 0) + delta };
    const remaining = next.originalAmountPaise - next.returnedPaise - next.discountedPaise - next.creditedPaise - next.paidPaise;
    batch.update(doc(fs, `businesses/${b}/bills/${billId}`), {
      [field]: next[field],
      remainingPaise: remaining,
      status: statusFor(remaining, bill.originalAmountPaise),
      lastEventKind: kind,
      lastEventId: evId,
      lastAuditId: a.auditId,
      ...o.billExtra,
    });
  }
  if (!o.skipAudit) batch.set(a.ref, a.data);
  return batch.commit();
}

async function reverseAdj(who: Person, b: string, kind: Kind, evId: string, o: { skipBill?: boolean } = {}) {
  let ev: Record<string, any> = {};
  await env.withSecurityRulesDisabled(async (ctx) => {
    ev = (await getDoc(doc(ctx.firestore(), `businesses/${b}/${COLL[kind]}/${evId}`))).data() ?? {};
  });
  const bill = await billNow(b, ev.billId);
  const fs = db(who);
  const batch = writeBatch(fs);
  const a = audit(fs, b, who.uid, `${kind}.reverse`, kind, evId);
  batch.update(doc(fs, `businesses/${b}/${COLL[kind]}/${evId}`), {
    status: "reversed",
    reversedAt: serverTimestamp(),
    reversedBy: who.uid,
    reversalReason: "Entered by mistake",
    lastAuditId: a.auditId,
  });
  if (!o.skipBill) {
    const field = FIELD[kind];
    const next = { ...bill, [field]: bill[field] - ev.amountPaise };
    const remaining = next.originalAmountPaise - next.returnedPaise - next.discountedPaise - next.creditedPaise - next.paidPaise;
    batch.update(doc(fs, `businesses/${b}/bills/${ev.billId}`), {
      [field]: next[field],
      remainingPaise: remaining,
      status: statusFor(remaining, bill.originalAmountPaise),
      lastEventKind: `${kind}_reversal`,
      lastEventId: evId,
      lastAuditId: a.auditId,
    });
  }
  batch.set(a.ref, a.data);
  return batch.commit();
}

describe("goods returned and other credits", () => {
  const viewer: Person = { uid: "viewer3", email: "viewer3@example.test" };
  const newBill = async (amount: number, partyId = "pr1") => {
    const billId = id("bill");
    await saveChunk(owner, "bizA", id("eb"), [{ id: billId, partyId, billNumber: "105", amount }]);
    return billId;
  };

  beforeAll(async () => {
    await env.clearFirestore();
    await createBusinessBatch(owner, "bizA", "A Traders");
    await inviteBatch(owner, "bizA", father.email, "entry_operator");
    await acceptBatch(father, "bizA");
    await inviteBatch(owner, "bizA", viewer.email, "viewer");
    await acceptBatch(viewer, "bizA");
    await addPartiesBatch(owner, "bizA", [{ id: "pr1", name: "ABC TRADERS" }, { id: "pr2", name: "XYZ AGENCY" }]);
  });

  it("Scenario C (return part): ₹10,000 bill, ₹2,000 returned -> ₹8,000 remaining, partial", async () => {
    const bill = await newBill(10_000_00);
    await assertSucceeds(recordAdj(father, "bizA", "return", bill, id("ret"), { amount: 2_000_00 }));
    const after = await billNow("bizA", bill);
    expect(after.returnedPaise).toBe(2_000_00);
    expect(after.remainingPaise).toBe(8_000_00);
    expect(after.status).toBe("partial");
  });

  it("a return of the full remaining amount settles the bill; one paisa more is refused", async () => {
    const bill = await newBill(500_00);
    await assertSucceeds(recordAdj(owner, "bizA", "return", bill, id("ret"), { amount: 200_00 }));
    await assertFails(recordAdj(owner, "bizA", "return", bill, id("ret"), { amount: 300_01 }));
    await assertSucceeds(recordAdj(owner, "bizA", "return", bill, id("ret"), { amount: 300_00 }));
    expect((await billNow("bizA", bill)).status).toBe("settled");
    await assertFails(recordAdj(owner, "bizA", "return", bill, id("ret"), { amount: 1 }));
  });

  it("bad amounts, dates, missing reason, wrong party are refused", async () => {
    const bill = await newBill(1_000_00);
    for (const amount of [0, -100, 10.5, "100", 100000000000001]) {
      await assertFails(recordAdj(owner, "bizA", "return", bill, id("ret"), { amount }));
    }
    await assertFails(recordAdj(owner, "bizA", "return", bill, id("ret"), { date: "2026-02-30x" }));
    await assertFails(recordAdj(owner, "bizA", "return", bill, id("ret"), { note: "" }));
    await assertFails(recordAdj(owner, "bizA", "return", bill, id("ret"), { partyId: "pr2" }));
  });

  it("the bill and the event must agree, and both must be written together with an audit", async () => {
    const bill = await newBill(1_000_00);
    await assertFails(recordAdj(owner, "bizA", "return", bill, id("ret"), { amount: 100_00, billDelta: 50_00 }));
    await assertFails(recordAdj(owner, "bizA", "return", bill, id("ret"), { skipBill: true }));
    await assertFails(recordAdj(owner, "bizA", "return", bill, id("ret"), { skipEvent: true }));
    await assertFails(recordAdj(owner, "bizA", "return", bill, id("ret"), { skipAudit: true }));
    await assertFails(recordAdj(owner, "bizA", "return", bill, id("ret"), { billExtra: { paidPaise: 1 } }));
    await assertFails(recordAdj(owner, "bizA", "return", bill, id("ret"), { billExtra: { status: "settled" } }));
    // An already-posted return cannot be counted on the bill a second time.
    const r = id("ret");
    await assertSucceeds(recordAdj(owner, "bizA", "return", bill, r, { amount: 100_00 }));
    const b2 = await billNow("bizA", bill);
    const fs = db(owner);
    const batch = writeBatch(fs);
    const a = audit(fs, "bizA", owner.uid, "return.record", "return", r);
    batch.update(doc(fs, `businesses/bizA/bills/${bill}`), {
      returnedPaise: b2.returnedPaise + 100_00, remainingPaise: b2.remainingPaise - 100_00,
      status: "partial", lastEventKind: "return", lastEventId: r, lastAuditId: a.auditId,
    });
    batch.set(a.ref, a.data);
    await assertFails(batch.commit());
    expect((await billNow("bizA", bill)).returnedPaise).toBe(100_00);
  });

  it("returns: owner and permitted bill entry yes; bill entry without permission and viewers no", async () => {
    const bill = await newBill(1_000_00);
    await assertFails(recordAdj(viewer, "bizA", "return", bill, id("ret")));
    await assertSucceeds(memberChangeBatch(owner, "bizA", father.uid, { permissions: { ...OPERATOR_PERMS, canRecordReturns: false } }));
    await assertFails(recordAdj(father, "bizA", "return", bill, id("ret")));
    await assertSucceeds(memberChangeBatch(owner, "bizA", father.uid, { permissions: OPERATOR_PERMS }));
    await assertSucceeds(recordAdj(father, "bizA", "return", bill, id("ret")));
  });

  it("other credits are owner-only and need a reason", async () => {
    const bill = await newBill(1_000_00);
    await assertFails(recordAdj(father, "bizA", "credit", bill, id("cr"), { note: "Rate difference" }));
    await assertFails(recordAdj(owner, "bizA", "credit", bill, id("cr"), { note: "x" }));
    await assertSucceeds(recordAdj(owner, "bizA", "credit", bill, id("cr"), { amount: 150_00, note: "Rate difference" }));
    const after = await billNow("bizA", bill);
    expect(after.creditedPaise).toBe(150_00);
    expect(after.remainingPaise).toBe(850_00);
  });

  it("reversing a return reopens the bill; it cannot be reversed twice; the bill can then be reversed", async () => {
    const bill = await newBill(1_000_00);
    const r = id("ret");
    await assertSucceeds(recordAdj(father, "bizA", "return", bill, r, { amount: 1_000_00 }));
    expect((await billNow("bizA", bill)).status).toBe("settled");
    await assertFails(reverseBatch(owner, "bizA", bill, "Wrong bill")); // something is posted against it
    await assertFails(reverseAdj(viewer, "bizA", "return", r));
    await assertFails(reverseAdj(owner, "bizA", "return", r, { skipBill: true }));
    await assertSucceeds(reverseAdj(father, "bizA", "return", r)); // the person who recorded it
    const after = await billNow("bizA", bill);
    expect(after.returnedPaise).toBe(0);
    expect(after.remainingPaise).toBe(1_000_00);
    expect(after.status).toBe("open");
    await assertFails(reverseAdj(owner, "bizA", "return", r));
    await assertSucceeds(reverseBatch(owner, "bizA", bill, "Wrong bill"));
  });

  it("a credit is reversed by the owner only; a reversed bill takes no returns", async () => {
    const bill = await newBill(1_000_00);
    const c = id("cr");
    await assertSucceeds(recordAdj(owner, "bizA", "credit", bill, c, { note: "Rate difference" }));
    await assertFails(reverseAdj(father, "bizA", "credit", c));
    await assertSucceeds(reverseAdj(owner, "bizA", "credit", c));
    await assertSucceeds(reverseBatch(owner, "bizA", bill, "Wrong bill"));
    await assertFails(recordAdj(owner, "bizA", "return", bill, id("ret")));
  });

  it("returns and credits cannot be deleted or edited", async () => {
    const bill = await newBill(1_000_00);
    const r = id("ret");
    await assertSucceeds(recordAdj(owner, "bizA", "return", bill, r));
    await assertFails(deleteDoc(doc(db(owner), `businesses/bizA/purchaseReturns/${r}`)));
    await assertFails(updateDoc(doc(db(owner), `businesses/bizA/purchaseReturns/${r}`), { amountPaise: 1 }));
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
