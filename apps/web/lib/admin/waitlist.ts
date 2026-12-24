/** Who is waiting to be let into a city (`admin_waitlist`, 0038_member_services.sql). */
import { errorText, type ErrorTable } from "../errors.ts";
import { words } from "../format.ts";

export type Waitlist = {
  city: { code: string; name: string; is_open: boolean; max_male_share: number };
  counts: { gender: string; waiting: number; admitted: number; oldest_at: string | null }[];
  waiting: {
    waitlist_id: string;
    phone_e164: string;
    gender: string;
    source: string | null;
    joined_at: string;
    /** Set once they have an account. */
    user_id: string | null;
    first_name: string | null;
  }[];
};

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

/** How someone just let in hears of it, from what `admin_admit_one` answered. */
export function admittedWords(told: unknown): { unheard: boolean; words: string } {
  if (told === "push") {
    return { unheard: false, words: "Let in. A notification is on its way to their phone." };
  }
  if (told === "sms") return { unheard: false, words: "Let in. A text is on its way to them." };
  if (told === "screen") {
    return { unheard: false, words: "Let in. They joined just now and see it on their screen." };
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
