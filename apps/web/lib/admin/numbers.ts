/** The launch numbers (`admin_metrics`, supabase/migrations/0027_ops.sql). */
import { rupees } from "../format.ts";

export type Tile = {
  key: string;
  value: number | null;
  numerator: number | null;
  denominator: number | null;
  target: number | null;
};

export type Week = {
  week: string;
  sent: number;
  mutual: number;
  booked: number;
  completed: number;
  both_showed: number;
  meet_again: number;
};

export type PartnerNumbers = {
  partner_id: string;
  name: string;
  city_code: string;
  events: number;
  members_brought: number;
  verified: number;
  passes: number;
  share_paise: number;
};

export type Metrics = {
  from_date: string;
  to_date: string;
  city_code: string | null;
  tiles: Tile[];
  weeks: Week[];
  partners: PartnerNumbers[];
};

export const funnelColumns = [
  { key: "sent", label: "Sent" },
  { key: "mutual", label: "Mutual yes" },
  { key: "booked", label: "Booked" },
  { key: "completed", label: "Completed" },
  { key: "both_showed", label: "Both came" },
  { key: "meet_again", label: "Meet again" },
] as const;

type Kind = "share" | "average" | "days" | "count";

const tiles: Record<string, { label: string; kind: Kind }> = {
  women_share: { label: "Women among verified members", kind: "share" },
  waitlist_to_verified: { label: "Waiting list who got verified", kind: "share" },
  mutual_rate: { label: "Introductions with two yeses", kind: "share" },
  booked_rate: { label: "Mutual yeses that booked", kind: "share" },
  show_up_rate: { label: "Dates where both came", kind: "share" },
  meet_again_rate: { label: "Dates where they would meet again", kind: "share" },
  paying_men: { label: "Men with a mutual yes who paid", kind: "share" },
  verified_per_event: { label: "Verified members per event", kind: "average" },
  days_to_first_intro: { label: "Days to the first introduction (median)", kind: "days" },
  dates_booked: { label: "Dates booked", kind: "count" },
  passes_sold: { label: "Date passes sold", kind: "count" },
};

/** Below this many, a percentage says more than the numbers bear out. */
export const SMALL_NUMBERS = 20;

const tidy = (value: number) => (Math.round(value * 10) / 10).toString();
const percent = (value: number) => `${Math.round(value * 100)}%`;

export type ShownTile = { label: string; value: string; note: string; missed: boolean };

export function shownTile(tile: Tile): ShownTile {
  const known = Object.hasOwn(tiles, tile.key) ? tiles[tile.key]! : null;
  const label = known?.label ?? tile.key.replaceAll("_", " ");
  const kind = known?.kind ?? "count";
  const n = tile.numerator ?? 0;
  const d = tile.denominator ?? 0;
  if (kind === "count") {
    return { label, value: String(tile.value ?? n), note: "in this period", missed: false };
  }
  if (tile.value === null || (kind !== "days" && d === 0)) {
    return { label, value: "None yet", note: targetNote(kind, tile.target), missed: false };
  }
  const small = d < SMALL_NUMBERS;
  let value: string;
  let count: string;
  if (kind === "share") {
    value = small ? `${n} of ${d}` : percent(tile.value);
    count = small ? "" : `${n} of ${d}`;
  } else if (kind === "average") {
    value = tidy(tile.value);
    count = `${n} from ${d} ${d === 1 ? "event" : "events"}`;
  } else {
    value = tidy(tile.value);
    count = `${d} ${d === 1 ? "member" : "members"}`;
  }
  // Few cases are not enough to say a target was missed.
  const missed =
    tile.target !== null &&
    !small &&
    (kind === "days" ? tile.value > tile.target : tile.value < tile.target);
  const note = [count, targetNote(kind, tile.target), missed ? "missed" : ""]
    .filter(Boolean)
    .join(" · ");
  return { label, value, note, missed };
}

function targetNote(kind: Kind, target: number | null): string {
  if (target === null) return "";
  if (kind === "share") return `target ${percent(target)}`;
  if (kind === "days") return `target ${tidy(target)} days or fewer`;
  return `target ${tidy(target)}`;
}

export function shareWords(paise: number): string {
  return rupees(paise);
}

/** A real `yyyy-mm-dd`, or nothing. */
export function dateParam(value: unknown): string | null {
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return null;
  const date = new Date(`${value}T00:00:00Z`);
  return !Number.isNaN(date.getTime()) && date.toISOString().startsWith(value) ? value : null;
}
