/** Words and checks for deleting an account from the public website. */

/** The number as Auth knows it, or null when it isn't an Indian mobile. */
export function indianMobile(typed: string): string | null {
  const digits = typed.replace(/[\s()-]/g, "").replace(/^(\+?91|0)(?=[6-9]\d{9}$)/, "");
  return /^[6-9]\d{9}$/.test(digits) ? `+91${digits}` : null;
}

type AuthProblem = { status?: number | undefined; code?: string | undefined };

/**
 * Why no code could be sent, or null to go on and ask for it. A number with no
 * account goes on too, so that nobody can learn who is a member here.
 */
export function sendProblem(error: AuthProblem): string | null {
  if (error.code === "otp_disabled") return null;
  if (error.status === 429) return "Too many codes were asked for. Wait an hour, then try again.";
  if (error.status === 403) {
    return "We can't send a code to this number. Write to us and we'll sort it out.";
  }
  if (error.status === 503) return "Codes aren't available right now. Try again later.";
  return "We couldn't send a code. Check your connection and try again.";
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
