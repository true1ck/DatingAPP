// What is configured. Without FCM_SERVICE_ACCOUNT nothing is pushed: rows stay
// in the app's list and only what must not be missed goes by SMS.
//   FCM_SERVICE_ACCOUNT  the Firebase service account file, JSON or base64
//   an SMS vendor        see _shared/sms.ts; MSG91 uses the template ids in
//                        notification_templates
import { fcmBaseUrl, fcmClient, googleOauthUrl, parseServiceAccount } from "../_shared/fcm.ts";
import { smsSender } from "../_shared/sms.ts";
import { type Env, processEnv } from "../_shared/stage.ts";
import type { PushDeps } from "./handler.ts";

export function pushFromEnv(
  env: Env = processEnv,
  fetchFn: typeof fetch = fetch,
): PushDeps["push"] {
  const value = env("FCM_SERVICE_ACCOUNT");
  if (!value) return undefined;
  try {
    const client = fcmClient(parseServiceAccount(value), {
      fcmUrl: fcmBaseUrl(env),
      oauthUrl: googleOauthUrl(env),
      fetchFn,
    });
    return (token, message) => client.send(token, message);
  } catch (error) {
    // Set but unusable: say so through the same alert as a refused key.
    console.error("fcm_not_usable", error instanceof Error ? error.message : "");
    return () => Promise.resolve("auth");
  }
}

export function smsFromEnv(env: Env = processEnv, fetchFn: typeof fetch = fetch): PushDeps["sms"] {
  const sender = smsSender(env, fetchFn);
  if (!sender) return undefined;
  return (phone, templateId, variables, text) =>
    sender.send(phone, { templateId, variables, text });
}

/** MSG91 can only send what is registered; see push-send's handler. */
export function smsNeedsTemplate(env: Env = processEnv): boolean {
  return smsSender(env)?.needsTemplate ?? true;
}
