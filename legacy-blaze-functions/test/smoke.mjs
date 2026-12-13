// M0 smoke test: run inside `firebase emulators:exec` (auth + firestore + functions).
// Creates an emulator-only user, calls the `ping` callable unauthenticated (must fail)
// and authenticated (must succeed). Talks only to 127.0.0.1 emulators.
const PROJECT = "demo-vendor-ledger";
const AUTH = "http://127.0.0.1:9099";
const FN = `http://127.0.0.1:5001/${PROJECT}/asia-south1/ping`;

async function call(idToken) {
  const res = await fetch(FN, {
    method: "POST",
    headers: { "Content-Type": "application/json", ...(idToken ? { Authorization: `Bearer ${idToken}` } : {}) },
    body: JSON.stringify({ data: {} }),
  });
  return { status: res.status, body: await res.json() };
}

const anon = await call(null);
if (anon.status !== 401) throw new Error(`unauthenticated ping should be 401, got ${anon.status}`);
console.log("PASS unauthenticated ping rejected (401)");

const signUp = await fetch(`${AUTH}/identitytoolkit.googleapis.com/v1/accounts:signUp?key=demo-api-key`, {
  method: "POST",
  headers: { "Content-Type": "application/json" },
  body: JSON.stringify({ email: `smoke-${Date.now()}@example.test`, password: "emulator-only-pw", returnSecureToken: true }),
}).then((r) => r.json());

const authed = await call(signUp.idToken);
if (authed.status !== 200 || authed.body.result?.ok !== true) {
  throw new Error(`authenticated ping failed: ${JSON.stringify(authed)}`);
}
console.log("PASS authenticated ping ok, uid =", authed.body.result.uid);
