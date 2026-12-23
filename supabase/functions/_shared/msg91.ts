// MSG91 "Flow" send for a DLT-registered template.
//
// NOT YET TRIED against a live account. The endpoint and body follow MSG91's
// published descriptions; before the M1 staging test, confirm the error format
// and the variable name in the registered template.
import { type Env, processEnv, vendorUrl } from "./stage.ts";

const REAL = "https://control.msg91.com";

export const msg91BaseUrl = (env: Env = processEnv): string =>
  vendorUrl("sms", "MSG91_BASE_URL", REAL, env);

export interface Msg91Account {
  authKey: string;
  templateId: string;
  /** From msg91BaseUrl(); the real host when left out. */
  baseUrl?: string;
}

export interface Msg91Config extends Msg91Account {
  /** Variable name inside the template that receives the code. */
  otpVar: string;
}

/** Sends one template to one number. */
export async function sendFlowViaMsg91(
  account: Msg91Account,
  phoneE164: string,
  variables: Record<string, string>,
  fetchFn: typeof fetch = fetch,
): Promise<void> {
  const response = await fetchFn(`${account.baseUrl ?? REAL}/api/v5/flow`, {
    method: "POST",
    headers: {
      authkey: account.authKey,
      "content-type": "application/json",
      accept: "application/json",
    },
    body: JSON.stringify({
      template_id: account.templateId,
      short_url: "0",
      recipients: [{ mobiles: phoneE164.replace(/^\+/, ""), ...variables }],
    }),
    signal: AbortSignal.timeout(4000), // Auth gives the hook 5 seconds.
  });
  const body = await response.json().catch(() => null);
  if (!response.ok || body?.type !== "success") {
    // The provider message is safe to log; the number and code are not.
    throw new Error(`msg91 send failed: ${response.status} ${body?.message ?? "no body"}`);
  }
}

export function sendOtpViaMsg91(
  config: Msg91Config,
  phoneE164: string,
  otp: string,
  fetchFn: typeof fetch = fetch,
): Promise<void> {
  return sendFlowViaMsg91(config, phoneE164, { [config.otpVar]: otp }, fetchFn);
}
