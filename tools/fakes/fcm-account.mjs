// A throwaway Firebase service account for the stand-ins, as one env line:
//   node tools/fakes/fcm-account.mjs >> supabase/functions/.env
// The key opens nothing: only the FCM stand-in in server.mjs will take it.
import { generateKeyPairSync } from "node:crypto";

const { privateKey } = generateKeyPairSync("rsa", {
  modulusLength: 2048,
  privateKeyEncoding: { type: "pkcs8", format: "pem" },
  publicKeyEncoding: { type: "spki", format: "pem" },
});
const account = {
  type: "service_account",
  project_id: "mila-local",
  private_key_id: "local",
  private_key: privateKey,
  client_email: "push@mila-local.iam.gserviceaccount.com",
};
console.log(`FCM_SERVICE_ACCOUNT=${Buffer.from(JSON.stringify(account)).toString("base64")}`);
