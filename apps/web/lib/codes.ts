/** Codes as `normalize_code` in the database stores them. */
export function normalizeCode(value: string): string | null {
  const code = value.replace(/[\s-]/g, "").toUpperCase();
  return /^[A-Z0-9]{4,20}$/.test(code) ? code : null;
}

export type CodeKind = "invite" | "partner" | "event";

export type CodeAnswer =
  | { state: "valid"; kind: CodeKind; cityCode: string }
  /** Unknown, used, expired or for a closed city: the page says the same. */
  | { state: "invalid" }
  | { state: "unavailable" };

/** Database answers that mean "this code won't do". */
export const BAD_CODE_ERRORS = ["code_invalid", "code_used", "code_expired", "city_closed"];

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function isUuid(value: string): boolean {
  return UUID.test(value);
}
