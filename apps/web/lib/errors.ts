// `error` and `notice` codes travel in the address bar. Only codes we know are
// turned into words, so a crafted link can't put text on a page.

export type ErrorTable = Readonly<Record<string, string>>;

export const GENERAL_ERROR = "That didn't work. Try again.";

const common: ErrorTable = {
  not_allowed: "Your role can't do this.",
  not_signed_in: "Sign in again.",
  not_found: "That no longer exists.",
};

export function errorText(table: ErrorTable, code: unknown): string | null {
  if (typeof code !== "string") return null;
  // hasOwn: "toString" and friends are not error codes.
  for (const known of [table, common]) {
    if (Object.hasOwn(known, code)) return known[code]!;
  }
  return GENERAL_ERROR;
}

/**
 * The stable code of a failed database call. Business errors carry theirs in the
 * message; anything else is logged, because nobody will see it otherwise.
 */
export function rpcCode(error: { code?: string; message: string }): string {
  if (error.code === "P0001") return error.message;
  if (error.code === "42501") return "not_allowed";
  console.error("database call failed", { code: error.code, message: error.message });
  return "server";
}
