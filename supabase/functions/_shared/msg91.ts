// MSG91 "Flow" send for a DLT-registered template.
//
// NOT YET TRIED against a live account. The endpoint and body follow MSG91's
// published descriptions; before the M1 staging test, confirm the error format
// and the variable name in the registered template.

export interface Msg91Config {
  authKey: string;
  templateId: string;
  /** Variable name inside the template that receives the code. */
  otpVar: string;
}

export async function sendOtpViaMsg91(
  config: Msg91Config,
  phoneE164: string,
  otp: string,
  fetchFn: typeof fetch = fetch,
): Promise<void> {
  const response = await fetchFn("https://control.msg91.com/api/v5/flow", {
    method: "POST",
    headers: {
      authkey: config.authKey,
      "content-type": "application/json",
      accept: "application/json",
    },
    body: JSON.stringify({
      template_id: config.templateId,
      short_url: "0",
      recipients: [{ mobiles: phoneE164.replace(/^\+/, ""), [config.otpVar]: otp }],
    }),
    signal: AbortSignal.timeout(4000), // Auth gives the hook 5 seconds.
  });
  const body = await response.json().catch(() => null);
  if (!response.ok || body?.type !== "success") {
    // The provider message is safe to log; the number and code are not.
    throw new Error(`msg91 send failed: ${response.status} ${body?.message ?? "no body"}`);
  }
}
