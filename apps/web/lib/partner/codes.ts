/** Invite codes a host makes (`partner_code_create`). */
import { errorText, type ErrorTable } from "../errors.ts";
import { normalizeCode } from "../codes.ts";
import type { PartnerCode } from "../rpc/partners.ts";

const badWord = "A code is 4 to 20 letters and numbers, from A to Z and 0 to 9.";
const badLimit = "The limit is from 1 to 100,000 people.";
const badName = "A name for a code is at most 40 characters.";

/** What the create form holds. An empty code means "make one up". */
export function codeFromForm(data: FormData): {
  code: string | null;
  event_id: string | null;
  max_uses: number | null;
  label: string | null;
  /** The inputs to mark, and what is wrong with each. */
  wrong: string[];
  problems: string[];
} {
  const typed = String(data.get("code") ?? "").trim();
  const code = typed ? normalizeCode(typed) : null;
  const limit = String(data.get("max_uses") ?? "").trim();
  const max = /^\d{1,6}$/.test(limit) ? Number(limit) : NaN;
  const label = String(data.get("label") ?? "").trim();
  const found = [
    typed && !code ? ["code", badWord] : null,
    limit && !(max >= 1 && max <= 100_000) ? ["max_uses", badLimit] : null,
    [...label].length > 40 ? ["label", badName] : null,
  ].filter((f) => f !== null);
  return {
    code,
    event_id: String(data.get("event_id") ?? "") || null,
    max_uses: limit && !Number.isNaN(max) ? max : null,
    label: label || null,
    wrong: found.map((f) => f[0]!),
    problems: found.map((f) => f[1]!),
  };
}

export function codeState(
  code: Pick<PartnerCode, "is_active" | "uses" | "max_uses" | "can_switch_on">,
): string {
  if (!code.is_active) return code.can_switch_on ? "Switched off" : "Stopped";
  return code.max_uses !== null && code.uses >= code.max_uses ? "Used up" : "Working";
}

const errors: ErrorTable = {
  code_taken: "That code is in use. Try another.",
  invalid_code: badWord,
  invalid_limit: badLimit,
  invalid_label: badName,
  invalid_event: "Choose one of your events that isn't cancelled.",
  too_many_codes: "You have 100 codes, which is the most. Write to us if you need more.",
  code_stopped: "That code was stopped for good. Make a new one.",
  not_found: "That code isn't there any more.",
  not_allowed: "Your partner account can't do this. Sign in again.",
};

/** Which input a refusal is about, to mark it. */
export const codeField: Readonly<Record<string, string>> = {
  code_taken: "code",
  invalid_code: "code",
  invalid_limit: "max_uses",
  invalid_label: "label",
  invalid_event: "event_id",
};

export function codeError(code: unknown): string | null {
  return errorText(errors, code);
}
