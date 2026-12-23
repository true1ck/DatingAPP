/** A host's share: to the paisa, by the month in India. */

const money = new Intl.NumberFormat("en-IN", {
  style: "currency",
  currency: "INR",
  minimumFractionDigits: 2,
});

/** "₹24.75"; a reversal reads "−₹24.75". */
export function paise(value: number): string {
  return `${value < 0 ? "−" : ""}${money.format(Math.abs(value) / 100)}`;
}

const month = new Intl.DateTimeFormat("en-IN", { month: "long", year: "numeric", timeZone: "UTC" });

/** "December 2026" from "2026-12-01". */
export function monthName(day: string): string {
  return month.format(new Date(`${day.slice(0, 7)}-01T00:00:00Z`));
}

/** "2026-12" from the address bar, as the day `partner_ledger_list` takes. */
export function monthDay(value: unknown): string | null {
  return typeof value === "string" && /^20\d\d-(0[1-9]|1[0-2])$/.test(value) ? `${value}-01` : null;
}

/** The first of the month it is now in India. */
export function thisMonth(now: Date = new Date()): string {
  const day = new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Kolkata" }).format(now);
  return `${day.slice(0, 7)}-01`;
}
