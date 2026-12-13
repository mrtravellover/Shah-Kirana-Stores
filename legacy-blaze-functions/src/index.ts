import { initializeApp } from "firebase-admin/app";
import { setGlobalOptions } from "firebase-functions/v2";
import { onCall, HttpsError } from "firebase-functions/v2/https";

initializeApp();

// Mumbai region, close to the users. Keep a low instance cap: this is a family app.
setGlobalOptions({ region: "asia-south1", maxInstances: 10 });

/** Health check used by smoke tests and the app's "server reachable" probe. */
export const ping = onCall((request) => {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "Sign in required.");
  }
  return { ok: true, uid: request.auth.uid, serverTime: new Date().toISOString() };
});

export {
  createBusiness,
  inviteMember,
  revokeInvite,
  listMyInvites,
  acceptInvite,
  setMemberActive,
  setMemberPermissions,
} from "./handlers/membership";
