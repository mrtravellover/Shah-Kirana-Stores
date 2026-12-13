// Integration-test helpers. Talk only to local emulators (127.0.0.1).
import { initializeApp, getApps } from "firebase-admin/app";
import { getAuth } from "firebase-admin/auth";
import { getFirestore } from "firebase-admin/firestore";

export const PROJECT = "demo-vendor-ledger";
const AUTH = "http://127.0.0.1:9099";
const FN = `http://127.0.0.1:5001/${PROJECT}/asia-south1`;

process.env.FIRESTORE_EMULATOR_HOST ??= "127.0.0.1:8080";
process.env.FIREBASE_AUTH_EMULATOR_HOST ??= "127.0.0.1:9099";
if (getApps().length === 0) initializeApp({ projectId: PROJECT });

export const adminDb = () => getFirestore();
export const adminAuth = () => getAuth();

export interface TestUser {
  uid: string;
  email: string;
  password: string;
  token: string;
}

let counter = 0;
export const uniq = (p: string) => `${p}${Date.now().toString(36)}${(counter++).toString(36)}`;

async function authCall(path: string, body: object) {
  const res = await fetch(`${AUTH}/identitytoolkit.googleapis.com/v1/${path}?key=demo-api-key`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ ...body, returnSecureToken: true }),
  });
  const json = await res.json();
  if (!res.ok) throw new Error(`auth ${path}: ${JSON.stringify(json)}`);
  return json as { localId: string; idToken: string };
}

export async function createUser(label: string, opts: { verified?: boolean; name?: string } = {}): Promise<TestUser> {
  const email = `${uniq(label)}@example.test`;
  const password = "emulator-only-pw";
  const r = await authCall("accounts:signUp", { email, password });
  if (opts.verified || opts.name) {
    await adminAuth().updateUser(r.localId, { emailVerified: !!opts.verified, displayName: opts.name });
  }
  const s = await authCall("accounts:signInWithPassword", { email, password });
  return { uid: r.localId, email, password, token: s.idToken };
}

/** Re-sign-in to refresh claims (e.g. after email verification). */
export async function refresh(u: TestUser): Promise<TestUser> {
  const s = await authCall("accounts:signInWithPassword", { email: u.email, password: u.password });
  return { ...u, token: s.idToken };
}

export interface CallResult<T = Record<string, unknown>> {
  ok: boolean;
  result?: T;
  status?: string;
  message?: string;
}

export async function call<T = Record<string, unknown>>(
  fn: string,
  user: TestUser | null,
  payload: object = {},
): Promise<CallResult<T>> {
  const res = await fetch(`${FN}/${fn}`, {
    method: "POST",
    headers: { "Content-Type": "application/json", ...(user ? { Authorization: `Bearer ${user.token}` } : {}) },
    body: JSON.stringify({ data: payload }),
  });
  const json = (await res.json()) as { result?: T; error?: { status: string; message: string } };
  if (json.error) return { ok: false, status: json.error.status, message: json.error.message };
  return { ok: true, result: json.result };
}
