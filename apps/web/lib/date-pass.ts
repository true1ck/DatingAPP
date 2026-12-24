/**
 * What the site says a first date costs. It follows the payments settings, read
 * when a page is asked for, so the home page, the terms and the refund rules
 * can't disagree with what the app charges.
 */
import { rupees } from "./format.ts";

export type DatePass = {
  enabled: boolean;
  pricePaise: number;
  /** Genders that aren't charged (`date_pass_free_genders`). */
  free: readonly string[];
};

const people: Readonly<Record<string, string>> = {
  woman: "women",
  man: "men",
  nonbinary: "non-binary people",
};

/** Null when the settings couldn't be read: nothing is then claimed. */
export function datePassOf(
  config: {
    date_pass: { enabled: boolean; price_paise: number };
    date_pass_free_genders?: string[];
  } | null,
): DatePass | null {
  if (!config) return null;
  return {
    enabled: config.date_pass.enabled,
    pricePaise: config.date_pass.price_paise,
    free: config.date_pass_free_genders ?? [],
  };
}

const charges = (pass: DatePass) =>
  pass.enabled && Object.keys(people).some((gender) => !pass.free.includes(gender));

/** "Women are not charged.", or nothing when everyone is. */
function notCharged(free: readonly string[]): string {
  const who = free.flatMap((g) => (Object.hasOwn(people, g) ? [people[g]!] : []));
  if (who.length === 0) return "";
  const list = who.join(" and ");
  return `${list.charAt(0).toUpperCase()}${list.slice(1)} are not charged.`;
}

/** The line under the home page's buttons. */
export function homePriceLine(pass: DatePass | null): string | null {
  if (!pass) return null;
  if (!charges(pass)) return "Free at present.";
  return [
    `Joining is free. A first date takes a date pass of ${rupees(pass.pricePaise)}, shown to you before you pay.`,
    notCharged(pass.free),
  ]
    .filter(Boolean)
    .join(" ");
}

/** The sentences the terms and the refund rules carry where the text says `{{date pass}}`. */
export function legalDatePass(pass: DatePass | null): string {
  if (!pass) return "If a date needs a date pass, its price is shown before you pay.";
  if (!charges(pass)) {
    return "Dates booked through Mila are free at present. If we introduce a paid date pass, its price will be shown before you pay.";
  }
  const free = notCharged(pass.free);
  return [
    `A first date booked through Mila needs a date pass of ${rupees(pass.pricePaise)}, shown to you before you pay.`,
    free
      ? `At most one person pays for a date. ${free} If both people would pay, the one who picks the time first pays.`
      : "One person pays for each date: the one who picks the time first.",
  ].join(" ");
}

export const DATE_PASS_MARK = "{{date pass}}";

export function withDatePass(markdown: string, pass: DatePass | null): string {
  return markdown.replaceAll(DATE_PASS_MARK, legalDatePass(pass));
}
