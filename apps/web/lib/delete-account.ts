/** Words and checks for deleting an account from the public website. */

/** The number as Auth knows it, or null when it isn't an Indian mobile. */
export function indianMobile(typed: string): string | null {
  const digits = typed.replace(/[\s()-]/g, "").replace(/^(\+?91|0)(?=[6-9]\d{9}$)/, "");
  return /^[6-9]\d{9}$/.test(digits) ? `+91${digits}` : null;
}

type AuthProblem = { status?: number | undefined; code?: string | undefined };

/**
 * Asks the sign-in function for a code without wanting an account. It answers
 * every number alike, so false only ever means that nothing could be asked.
 * Server side: the browser goes through /delete-account/code.
 */
export async function requestCode(
  phone: string,
  api: { url: string; key: string; headers: Record<string, string> },
  send: typeof fetch = fetch,
): Promise<boolean> {
  try {
    const response = await send(`${api.url}/functions/v1/auth-otp`, {
      method: "POST",
      headers: { ...api.headers, apikey: api.key, "content-type": "application/json" },
      body: JSON.stringify({ phone, create_user: false }),
      signal: AbortSignal.timeout(10_000),
    });
    return response.ok;
  } catch {
    return false;
  }
}

/** Why no code was asked for, or null to go on. Never depends on the number's account. */
export function codeRequestProblem(status: number): string | null {
  if (status === 200) return null;
  if (status === 400) return "Enter a 10 digit Indian mobile number.";
  if (status === 429) return "Too many tries. Wait a minute and try again.";
  return "Codes aren't available right now. Try again later.";
}

export function verifyProblem(error: AuthProblem): string {
  if (error.status === 429) return "Too many wrong codes. Try again in 15 minutes.";
  if (error.code === "user_banned") {
    return "This account is closed. Write to us to have it erased.";
  }
  if (error.status === 403 || error.code === "otp_expired") {
    return "That code is wrong or has run out.";
  }
  return "That didn't work. Try again.";
}

const refusals: Readonly<Record<string, string>> = {
  account_closed: "This account is closed. Write to us to have it erased.",
  not_allowed: "This account also has a staff role. Ask an owner to remove it first.",
  not_found: "There is no member account here to delete. Write to us if you think there is.",
  not_signed_in: "Your sign-in ran out. Start again.",
};

export function deleteProblem(code: string): string {
  return Object.hasOwn(refusals, code) ? refusals[code]! : "That didn't work. Try again.";
}
