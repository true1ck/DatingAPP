/** Cafés and their times: form parsing, grouping and the low-supply rule. */
import { errorText, type ErrorTable } from "../errors.ts";
import { formatClock, formatDateTime, words } from "../format.ts";
import type { AdminSlot, AdminVenue } from "../rpc/venues.ts";

/**
 * Fewer free places than this in a city's next seven days raises the
 * `slots_low` alert (`check_slot_supply` in 0019_dates.sql).
 */
export const LOW_SUPPLY = 6;

export const PHOTO_MAX_BYTES = 8 * 1024 * 1024;

const zone = "Asia/Kolkata";
const dayFormat = new Intl.DateTimeFormat("en-CA", { timeZone: zone });
const clockFormat = new Intl.DateTimeFormat("en-GB", {
  timeZone: zone,
  hour: "2-digit",
  minute: "2-digit",
  hourCycle: "h23",
});

/** The Indian date of an instant, as YYYY-MM-DD. */
export function indianDay(at: Date | string): string {
  return dayFormat.format(typeof at === "string" ? new Date(at) : at);
}

/** "7 PM" or "7:30 PM", Indian time. */
export function indianClock(iso: string): string {
  return formatClock(clockFormat.format(new Date(iso)));
}

export function addDays(day: string, days: number): string {
  return new Date(Date.parse(`${day}T12:00:00Z`) + days * 86_400_000).toISOString().slice(0, 10);
}

/** Day of the week by ISO number: 1 is Monday. */
export function isoWeekday(day: string): number {
  return ((new Date(`${day}T12:00:00Z`).getUTCDay() + 6) % 7) + 1;
}

export type Supply = { code: string; name: string; cafes: number; free: number; low: boolean };

type City = { code: string; name: string; weekly_matching_open: boolean };

/** Free places at each city's real cafés in the next seven days. */
export function supplyByCity(cities: City[], venues: AdminVenue[]): Supply[] {
  return cities.flatMap((city) => {
    const real = venues.filter((v) => v.city_code === city.code && v.is_active && !v.is_test);
    // A city with no café and no weekly matching doesn't need times yet.
    if (!city.weekly_matching_open && real.length === 0) return [];
    const free = real.reduce((sum, v) => sum + v.free_slots_7d, 0);
    return [
      { code: city.code, name: city.name, cafes: real.length, free, low: free < LOW_SUPPLY },
    ];
  });
}

export type SlotDay = { day: string; slots: AdminSlot[] };

/** Times under the Indian date they fall on, in the order given. */
export function slotDays(slots: AdminSlot[]): SlotDay[] {
  const days: SlotDay[] = [];
  for (const slot of slots) {
    const day = indianDay(slot.starts_at);
    const last = days.at(-1);
    if (last?.day === day) last.slots.push(slot);
    else days.push({ day, slots: [slot] });
  }
  return days;
}

/** A time that can still be cancelled: ahead of us and not already cancelled. */
export function canCancel(slot: AdminSlot, now: Date = new Date()): boolean {
  return !slot.cancelled_at && new Date(slot.starts_at) > now;
}

/**
 * "12.9716, 77.5946", as Google Maps copies it, or a Maps link with "@lat,lng".
 * Null when left empty.
 */
export function parsePosition(text: string): { lat: number; lng: number } | null | "invalid" {
  const value = text.trim();
  if (!value) return null;
  const pair = "(-?\\d{1,3}(?:\\.\\d+)?)\\s*,\\s*(-?\\d{1,3}(?:\\.\\d+)?)";
  const match =
    new RegExp(`^\\(?\\s*${pair}\\s*\\)?$`).exec(value) ??
    (/^https:\/\//.test(value) ? new RegExp(`@${pair}`).exec(value) : null);
  if (!match) return "invalid";
  const [lat, lng] = [Number(match[1]), Number(match[2])];
  return Math.abs(lat) <= 90 && Math.abs(lng) <= 180 ? { lat, lng } : "invalid";
}

/** The kind of picture, from its first bytes: the name and type sent can't be trusted. */
export function pictureType(bytes: Uint8Array): { type: string; ext: string } | null {
  const starts = (at: number, ...expected: number[]) =>
    expected.every((byte, i) => bytes[at + i] === byte);
  if (starts(0, 0xff, 0xd8, 0xff)) return { type: "image/jpeg", ext: "jpg" };
  if (starts(0, 0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a)) {
    return { type: "image/png", ext: "png" };
  }
  // "RIFF" then, after four bytes of size, "WEBP".
  if (starts(0, 0x52, 0x49, 0x46, 0x46) && starts(8, 0x57, 0x45, 0x42, 0x50)) {
    return { type: "image/webp", ext: "webp" };
  }
  return null;
}

const text = (data: FormData, name: string) => String(data.get(name) ?? "").trim();

export type VenueFields = {
  id?: string;
  name: string;
  address: string;
  area_id: string;
  lat: number | null;
  lng: number | null;
  first_date_menu: string;
  is_active: boolean;
  is_test?: boolean;
  partner_id: string | null;
  contact_name: string;
  contact_email: string;
  contact_phone: string;
};

/** What the café form holds, and the fields that can be told apart as wrong here. */
export function venueFields(data: FormData): { fields: VenueFields; wrong: string[] } {
  const id = text(data, "id");
  const position = parsePosition(text(data, "position"));
  const fields: VenueFields = {
    ...(id ? { id } : {}),
    name: text(data, "name"),
    address: text(data, "address"),
    area_id: text(data, "area_id"),
    lat: position && position !== "invalid" ? position.lat : null,
    lng: position && position !== "invalid" ? position.lng : null,
    first_date_menu: text(data, "first_date_menu"),
    is_active: data.get("is_active") === "on",
    partner_id: text(data, "partner_id") || null,
    contact_name: text(data, "contact_name"),
    contact_email: text(data, "contact_email"),
    contact_phone: text(data, "contact_phone"),
    // Only chosen when the café is added: it decides which accounts ever see it.
    ...(id ? {} : { is_test: data.get("is_test") === "on" }),
  };
  const wrong = [
    fields.name.length < 1 || fields.name.length > 80 ? "name" : null,
    fields.address.length < 1 || fields.address.length > 300 ? "address" : null,
    fields.area_id ? null : "area_id",
    position === "invalid" ? "position" : null,
    fields.first_date_menu.length > 500 ? "first_date_menu" : null,
    fields.contact_name.length > 80 ? "contact_name" : null,
    fields.contact_email && !/^[^\s@<>"',;]+@[^\s@<>"',;]+\.[^\s@<>"',;]+$/.test(fields.contact_email)
      ? "contact_email"
      : null,
    fields.contact_phone && !/^\+?[0-9 ()-]{6,20}$/.test(fields.contact_phone)
      ? "contact_phone"
      : null,
  ].filter((f) => f !== null);
  return { fields, wrong };
}

const FIELD_HELP: Readonly<Record<string, string>> = {
  name: "Name: 1 to 80 characters.",
  address: "Address: 1 to 300 characters.",
  area_id: "Area: pick one from the list.",
  city_code: "Area: pick one from the list.",
  position: "Map position: two numbers such as 12.9716, 77.5946, or leave it empty.",
  lat: "Map position: two numbers such as 12.9716, 77.5946, or leave it empty.",
  lng: "Map position: two numbers such as 12.9716, 77.5946, or leave it empty.",
  first_date_menu: "First-date menu: up to 500 characters.",
  partner_id: "Run by: pick a partner from the list, or none.",
  contact_name: "Contact name: up to 80 characters.",
  contact_email: "Contact email: one full address, or leave it empty.",
  contact_phone: "Contact phone: digits, spaces and an optional +, or leave it empty.",
  photo: "Picture: a JPEG, PNG or WebP file under 8 MB.",
};

/** One line for each field that needs a look, without repeats. */
export function fieldProblems(fields: string[]): string[] {
  return [...new Set(fields.map((f) => (Object.hasOwn(FIELD_HELP, f) ? FIELD_HELP[f]! : f)))];
}

export type SlotArgs = {
  weekdays: number[];
  times: string[];
  from_date: string;
  weeks: number;
  capacity: number;
  duration_min: number;
};

const DAY = /^\d{4}-\d{2}-\d{2}$/;
const CLOCK = /^([01]\d|2[0-3]):[0-5]\d$/;

const whole = (value: string, min: number, max: number): number | null => {
  const n = /^\d{1,4}$/.test(value) ? Number(value) : NaN;
  return n >= min && n <= max ? n : null;
};

/**
 * The arguments for `admin_venue_slots_bulk` from either times form: "once" has
 * one date and time, "weekly" has days, up to four times and a number of weeks.
 */
export function slotArgs(data: FormData): SlotArgs | { problems: string[] } {
  const once = text(data, "repeat") === "once";
  const from_date = text(data, "from_date");
  const times = [
    ...new Set(
      (once ? ["time_1"] : ["time_1", "time_2", "time_3", "time_4"])
        .map((name) => text(data, name).slice(0, 5))
        .filter((value) => CLOCK.test(value)),
    ),
  ];
  const dated = DAY.test(from_date) && !Number.isNaN(Date.parse(`${from_date}T12:00:00Z`));
  const weekdays = once
    ? dated
      ? [isoWeekday(from_date)]
      : []
    : [...new Set(data.getAll("days").map((d) => whole(String(d), 1, 7)))].filter(
        (d) => d !== null,
      );
  const weeks = once ? 1 : whole(text(data, "weeks"), 1, 8);
  const capacity = whole(text(data, "capacity"), 1, 20);
  const duration_min = whole(text(data, "duration_min"), 15, 240);

  const problems = [
    dated ? null : "Pick a date.",
    !once && weekdays.length === 0 ? "Tick at least one day." : null,
    times.length === 0 ? "Give at least one time." : null,
    weeks === null ? "Weeks: 1 to 8." : null,
    capacity === null ? "Dates at once: 1 to 20." : null,
    duration_min === null ? "Length: 15 to 240 minutes." : null,
  ].filter((p) => p !== null);
  if (problems.length > 0) return { problems };
  return {
    weekdays,
    times,
    from_date,
    weeks: weeks!,
    capacity: capacity!,
    duration_min: duration_min!,
  };
}

const errors: ErrorTable = {
  not_found: "That café or time no longer exists.",
  reason_required: "Say why, in 5 to 500 characters.",
  too_late: "That time has already started, so it can't be cancelled.",
  invalid_venue: "Check what you entered.",
  partner_off:
    "Its partner is switched off, so it can't be opened for dates. Switch the partner on first, or choose another under “Run by”.",
  photo_failed: "The café is saved, but the picture didn't upload. Choose the picture again.",
};

export function venueError(code: unknown): string | null {
  return errorText(errors, code);
}

const plural = (n: number, one: string, many = `${one}s`) => `${n} ${n === 1 ? one : many}`;

type Query = Record<string, string | string[] | undefined>;

const count = (value: Query[string]) =>
  typeof value === "string" && /^\d{1,6}$/.test(value) ? Number(value) : null;

/** What just happened, from the code and counts in the address. */
export function venueNotice(query: Query): string | null {
  const code = query.notice;
  if (code === "saved") return "Saved.";
  if (code === "created") return "Café added. Now add the times it can take dates.";
  if (code === "added") {
    const created = count(query.created) ?? 0;
    const skipped = count(query.skipped) ?? 0;
    const free = count(query.free);
    return [
      created === 0 ? "Nothing added." : `Added ${plural(created, "time")}.`,
      skipped > 0 ? `${skipped} skipped: already there, or in the past.` : null,
      free === null ? null : `The city now has ${plural(free, "free place")} in the next 7 days.`,
    ]
      .filter(Boolean)
      .join(" ");
  }
  if (code === "cancelled") {
    const moved = count(query.moved) ?? 0;
    return moved === 0
      ? "Time cancelled. No dates were on it."
      : `Time cancelled. ${plural(moved, "date")} went back to choosing a time, and both people were told.`;
  }
  return null;
}

/** What cancelling this time does to the people on it, said before it is done. */
export function cancelEffect(booked: number): string {
  if (booked === 0) {
    return "No dates are on this time. Members stop being offered it.";
  }
  const both = booked === 1 ? "Both people are" : "Everyone on them is";
  return `${plural(booked, "date")} ${booked === 1 ? "is" : "are"} on this time, booked or being booked. ${both} told, anything paid is refunded in full, and they're offered other times. Those dates don't come back to this one.`;
}

/** What `admin_slot_history` says about a time that was taken off sale. */
export type SlotHistory = {
  cancellations: {
    at: string;
    by_kind: string;
    by: string | null;
    reason: string | null;
    dates_moved: number | null;
  }[];
  dates: {
    date_id: string;
    /** How far the date had got with this time. */
    was: string;
    /** Where it stands today, and the time it has now where it has one. */
    status: string;
    starts_at: string | null;
    venue_name: string | null;
    members: { id: string; first_name: string | null }[];
  }[];
};

export function cancelledBy(cancellation: { by_kind: string; by: string | null }): string {
  const who = cancellation.by_kind === "partner" ? "the café" : "staff";
  return cancellation.by ? `${who} (${cancellation.by})` : who;
}

/** What a date had got to with a cancelled time, and where it stands today. */
export function heldWords(date: {
  was: string;
  status: string;
  starts_at: string | null;
  venue_name: string | null;
}): string {
  const had =
    date.was === "booked"
      ? "had booked"
      : date.was === "pending_payment"
        ? "was paying for it"
        : "was choosing it";
  const at = date.starts_at
    ? `${formatDateTime(date.starts_at)}${date.venue_name ? ` at ${date.venue_name}` : ""}`
    : null;
  const now: Record<string, string> = {
    pending_slot: at ? `now holding ${at}, not yet confirmed` : "now picking another time",
    pending_payment: at ? `now paying for ${at}` : "now picking another time",
    booked: at ? `now booked for ${at}` : "now booked for another time",
    cancelled: "the date was called off afterwards",
    completed: "the date took place at another time",
    no_show: "the date was marked as a no-show",
  };
  return `${had}, moved off; ${Object.hasOwn(now, date.status) ? now[date.status]! : words(date.status)}`;
}
