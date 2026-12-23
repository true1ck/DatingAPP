/** Invite codes a host makes (`partner_code_create`). */
import { errorText, type ErrorTable } from "../errors.ts";
import { normalizeCode } from "../codes.ts";
import type { PartnerCode } from "../rpc/partners.ts";

/** What the create form holds. An empty code means "make one up". */
export function codeFromForm(data: FormData): {
  code: string | null;
  event_id: string | null;
  max_uses: number | null;
  wrong: string[];
} {
  const typed = String(data.get("code") ?? "").trim();
  const code = typed ? normalizeCode(typed) : null;
  const limit = String(data.get("max_uses") ?? "").trim();
  const max = /^\d{1,6}$/.test(limit) ? Number(limit) : NaN;
  const wrong = [
    typed && !code ? "code" : null,
    limit && !(max >= 1 && max <= 100_000) ? "max_uses" : null,
  ].filter((f) => f !== null);
  return {
    code,
    event_id: String(data.get("event_id") ?? "") || null,
    max_uses: limit && !Number.isNaN(max) ? max : null,
    wrong,
  };
}

export function codeState(code: Pick<PartnerCode, "is_active" | "uses" | "max_uses">): string {
  if (!code.is_active) return "Stopped";
  return code.max_uses !== null && code.uses >= code.max_uses ? "Used up" : "Working";
}

const errors: ErrorTable = {
  code_taken: "That code is in use. Try another.",
  invalid_code:
    "Use 4 to 20 letters and numbers, a limit of 1 to 100,000, and one of your events that isn't cancelled. You can have up to 100 codes.",
  not_allowed: "Your partner account can't do this. Sign in again.",
};

export function codeError(code: unknown): string | null {
  return errorText(errors, code);
}
