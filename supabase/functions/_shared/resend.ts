// Email through Resend. Not yet tried against a live account.
import { type Env, processEnv, vendorUrl } from "./stage.ts";

export const resendBaseUrl = (env: Env = processEnv): string =>
  vendorUrl("email", "RESEND_BASE_URL", "https://api.resend.com", env);

export interface ResendAccount {
  apiKey: string;
  from: string;
  baseUrl: string;
}

export async function sendViaResend(
  account: ResendAccount,
  message: { to: string[]; subject: string; text: string },
  fetchFn: typeof fetch = fetch,
  /** Resend drops a second send with the same key within a day. */
  idempotencyKey?: string,
): Promise<void> {
  const response = await fetchFn(`${account.baseUrl}/emails`, {
    method: "POST",
    headers: {
      authorization: `Bearer ${account.apiKey}`,
      "content-type": "application/json",
      ...(idempotencyKey ? { "idempotency-key": idempotencyKey } : {}),
    },
    body: JSON.stringify({ from: account.from, ...message }),
    signal: AbortSignal.timeout(10_000),
  });
  await response.body?.cancel();
  // The response can quote addresses, so only the status is logged.
  if (!response.ok) throw new Error(`resend send failed: ${response.status}`);
}
