/** Who is waiting to be let into a city (`admin_waitlist`, 0038_member_services.sql). */
import { errorText, type ErrorTable } from "../errors.ts";
import { words } from "../format.ts";

export type Waitlist = {
  city: { code: string; name: string; is_open: boolean; max_male_share: number };
  counts: { gender: string; waiting: number; admitted: number; oldest_at: string | null }[];
  /** Everyone who ever joined this city's list, by where they came from. */
  sources: { source: string; partner: string | null; joined: number; admitted: number }[];
  waiting: {
    waitlist_id: string;
    phone_e164: string;
    gender: string;
    source: string | null;
    /** The partner behind a `partner:CODE` source. */
    partner: string | null;
    joined_at: string;
    /** Set once they have an account. */
    user_id: string | null;
    first_name: string | null;
  }[];
};

/** Where a place came from (`waitlist.source`), in words; null for nowhere in particular. */
export function sourceWords(source: string | null, partner: string | null): string | null {
  if (!source || source === "organic") return null;
  if (source === "invite") return "an invite code";
  if (source.startsWith("partner:")) {
    const code = source.slice("partner:".length);
    return partner ? `${partner} (code ${code})` : `partner code ${code}`;
  }
  return `the link tagged “${source}”`;
}

/** Why more men may be waiting than others, in the city's own numbers. */
export function balanceWords(city: Waitlist["city"]): string {
  if (!city.is_open) return `${city.name} isn't open yet: everyone waits until it opens.`;
  const share = Math.round(city.max_male_share * 100);
  return `Men are let in while they are no more than ${share}% of members. Others are let in at once.`;
}

export function genderWords(gender: string): string {
  const known: Record<string, string> = { man: "Men", woman: "Women", nonbinary: "Nonbinary" };
  return Object.hasOwn(known, gender) ? known[gender]! : words(gender);
}

/** Whether a notification or text queued now waits for 8 AM (`enqueue_notification`). */
function quietInIndia(now: Date): boolean {
  const hour = Number(
    new Intl.DateTimeFormat("en-GB", { hour: "2-digit", hourCycle: "h23", timeZone: "Asia/Kolkata" })
      .format(now),
  );
  return hour >= 22 || hour < 8;
}

/** How someone just let in hears of it, from what `admin_admit_one` answered. */
export function admittedWords(told: unknown, now = new Date()): { unheard: boolean; words: string } {
  const held = quietInIndia(now);
  if (told === "push") {
    return {
      unheard: false,
      words: held
        ? "Let in. It's night in India, so the notification reaches their phone at 8 AM."
        : "Let in. A notification is on its way to their phone.",
    };
  }
  if (told === "sms") {
    return {
      unheard: false,
      words: held
        ? "Let in. A text goes to them at 8 AM India time: none are sent at night."
        : "Let in. A text is on its way to them.",
    };
  }
  if (told === "nothing") {
    return {
      unheard: true,
      words:
        "Let in, but nothing tells them: they have no app notifications and there is no text template for this message (SMS_TEMPLATE_WAITLIST_ADMITTED). Ring them and say they can open Mila now.",
    };
  }
  return { unheard: false, words: "Let in." };
}

const messages: ErrorTable = {
  not_found: "They are no longer waiting.",
  not_allowed: "Your role can't do this.",
};

export function waitlistError(code: unknown): string | null {
  return errorText(messages, code);
}
