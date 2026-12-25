/** What cafés say about who came (supabase/migrations/0302_cafe_attendance.sql). */

export type CafeRecord = { date_id: string; user_id: string; came: boolean; at: string };

/** A date where a café says someone didn't come (`admin_cafe_no_shows`). */
export type CafeNoShow = {
  date_id: string;
  venue: string;
  starts_at: string;
  people: { id: string; first_name: string | null; came: boolean | null }[];
  /** The outcome of a claim by one of the two, once there is one. */
  claim: "disputed" | "penalty" | "upheld" | "lifted" | null;
  claimed: boolean;
};

/** The café's word on one person at one date. */
export function cafeWords(
  records: readonly CafeRecord[],
  dateId: string,
  userId: string,
  name: string,
): string {
  const said = records.find((r) => r.date_id === dateId && r.user_id === userId);
  if (!said) return `The café has not said whether ${name} came.`;
  return said.came ? `The café says ${name} came.` : `The café says ${name} did not come.`;
}

const claims: Record<NonNullable<CafeNoShow["claim"]>, string> = {
  disputed: "The two disagree: the claim is waiting for a decision.",
  penalty: "Already counted as a no-show.",
  upheld: "A claim was upheld.",
  lifted: "A claim was lifted.",
};

export function cafeClaimWords(item: Pick<CafeNoShow, "claim" | "claimed">): string {
  if (item.claim) return claims[item.claim];
  return item.claimed
    ? "One of them said the other didn't come."
    : "Neither of them has said so. Ask them before you act.";
}
