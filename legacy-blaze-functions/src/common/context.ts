import { createHash } from "node:crypto";
import { getFirestore, FieldValue, type Transaction, type DocumentData } from "firebase-admin/firestore";
import { HttpsError, type CallableRequest } from "firebase-functions/v2/https";
import type { Permissions, PermissionKey, Role } from "../domain/roles";

export const db = () => getFirestore();

export interface Caller {
  uid: string;
  email: string | null;
  emailVerified: boolean;
  authTimeSec: number;
  name: string | null;
}

export function requireAuth(request: CallableRequest<unknown>): Caller {
  const auth = request.auth;
  if (!auth) throw new HttpsError("unauthenticated", "Please sign in.");
  const t = auth.token;
  return {
    uid: auth.uid,
    email: typeof t.email === "string" ? t.email.toLowerCase() : null,
    emailVerified: t.email_verified === true,
    authTimeSec: typeof t.auth_time === "number" ? t.auth_time : 0,
    name: typeof t.name === "string" ? t.name : null,
  };
}

/** Sensitive actions need a sign-in within the last 5 minutes. */
export function requireRecentLogin(caller: Caller, maxAgeSec = 300): void {
  const age = Math.floor(Date.now() / 1000) - caller.authTimeSec;
  if (age > maxAgeSec) {
    throw new HttpsError("failed-precondition", "Please enter your password again to continue.", {
      reason: "recent-login-required",
    });
  }
}

export interface Member {
  uid: string;
  role: Role;
  active: boolean;
  permissions: Permissions;
  email?: string;
  displayName?: string;
}

export const businessRef = (businessId: string) => db().doc(`businesses/${businessId}`);
export const memberRef = (businessId: string, uid: string) => db().doc(`businesses/${businessId}/members/${uid}`);

/** Loads the caller's membership inside a transaction; rejects if missing or inactive. */
export async function requireMember(tx: Transaction, businessId: string, uid: string): Promise<Member> {
  const snap = await tx.get(memberRef(businessId, uid));
  if (!snap.exists) throw new HttpsError("permission-denied", "You are not a member of this business.");
  const m = snap.data() as Member;
  if (m.active !== true) throw new HttpsError("permission-denied", "Your access to this business has been removed.");
  return m;
}

export function requireOwner(m: Member): void {
  if (m.role !== "owner") throw new HttpsError("permission-denied", "Only the owner can do this.");
}

export function requirePermission(m: Member, key: PermissionKey): void {
  if (m.role === "owner") return;
  if (m.role === "viewer" || m.permissions?.[key] !== true) {
    throw new HttpsError("permission-denied", "You do not have permission to do this.");
  }
}

const ID_RE = /^[A-Za-z0-9_-]{8,64}$/;
export function requireId(v: unknown, label: string): string {
  if (typeof v !== "string" || !ID_RE.test(v)) throw new HttpsError("invalid-argument", `${label} is invalid.`);
  return v;
}

export function requireText(v: unknown, label: string, min: number, max: number): string {
  if (typeof v !== "string") throw new HttpsError("invalid-argument", `${label} is required.`);
  const s = v.trim().replace(/\s+/g, " ");
  if (s.length < min || s.length > max) {
    throw new HttpsError("invalid-argument", `${label} must be ${min}–${max} characters.`);
  }
  return s;
}

const EMAIL_RE = /^[^\s@/]+@[^\s@/]+\.[^\s@/]+$/;
export function requireEmail(v: unknown): string {
  if (typeof v !== "string" || !EMAIL_RE.test(v.trim())) {
    throw new HttpsError("invalid-argument", "Enter a valid email address.");
  }
  return v.trim().toLowerCase();
}

export function emailKey(email: string): string {
  return createHash("sha256").update(email.toLowerCase()).digest("hex").slice(0, 40);
}

export function writeAudit(
  tx: Transaction,
  businessId: string,
  entry: {
    actorUid: string;
    action: string;
    entityType: string;
    entityId: string;
    before?: DocumentData | null;
    after?: DocumentData | null;
    reason?: string | null;
  },
): void {
  const ref = db().collection(`businesses/${businessId}/auditLogs`).doc();
  tx.set(ref, {
    ...entry,
    before: entry.before ?? null,
    after: entry.after ?? null,
    reason: entry.reason ?? null,
    createdAt: FieldValue.serverTimestamp(),
  });
}
