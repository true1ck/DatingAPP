/**
 * Settings, switches and cities (`admin_config` and the calls that change them,
 * supabase/migrations/0027_ops.sql). The inputs follow the database's rule for
 * each setting; the database checks every value again.
 */
import { errorText, type ErrorTable } from "../errors.ts";
import { rupees, weekdayName, words } from "../format.ts";

export type Json = null | boolean | number | string | Json[] | { [key: string]: Json };

export type Setting = {
  key: string;
  value: Json;
  is_public: boolean;
  description: string;
  updated_at: string;
  editable: boolean;
};

export type Flag = { key: string; city_code: string | null; enabled: boolean; supported: boolean };

export type City = {
  code: string;
  name: string;
  is_open: boolean;
  weekly_matching_open: boolean;
  require_pair_review: boolean;
  max_male_share: number;
};

export type Change = {
  at: string;
  by: string | null;
  action: string;
  key: string | null;
  before: Json;
  after: Json;
};

export type AdminConfig = {
  config: Setting[];
  flags: Flag[];
  cities: City[];
  history: Change[];
};

export type Area = {
  area_id: string;
  city_code: string;
  name: string;
  lat: number;
  lng: number;
  members: number;
  venues: number;
};

export type Travel = { from_area_id: string; to_area_id: string; minutes: number };

export type Part = {
  name: string;
  label: string;
  type: "int" | "number" | "text" | "email" | "url" | "version";
  /** An empty box means `null`; otherwise empty is kept or refused. */
  blank?: "null" | "keep";
  min?: number;
  max?: number;
};

export type Spec =
  | { kind: "bool" }
  | { kind: "int"; min: number; max: number }
  /** Paise in the database, rupees on screen. */
  | { kind: "money" }
  | { kind: "number"; min: number; max: number }
  | {
      kind: "text";
      input: "text" | "email" | "url" | "tel" | "time" | "textarea";
      blank: "empty" | "null" | "refuse";
      hint: string;
    }
  | { kind: "choice"; numeric: boolean; options: { value: string; label: string }[] }
  /** "HH:MM-HH:MM". */
  | { kind: "window" }
  | { kind: "group"; parts: Part[]; hint: string }
  | { kind: "genders" }
  | { kind: "words" }
  /** A setting this page doesn't know yet. */
  | { kind: "json" }
  | { kind: "fixed"; why: string };

const int = (min: number, max: number): Spec => ({ kind: "int", min, max });
const text = (
  input: "text" | "email" | "url" | "tel" | "time" | "textarea",
  blank: "empty" | "null" | "refuse",
  hint: string,
): Spec => ({ kind: "text", input, blank, hint });

const contact: Spec = {
  kind: "group",
  hint: "Both may be left empty.",
  parts: [
    { name: "name", label: "Name", type: "text", blank: "keep" },
    { name: "email", label: "Email address", type: "email", blank: "keep" },
  ],
};

const gendered = (min: number, max: number): Part[] => [
  { name: "woman", label: "Women", type: "int", min, max },
  { name: "man", label: "Men", type: "int", min, max },
  { name: "nonbinary", label: "Nonbinary members", type: "int", min, max },
];

const weight = (name: string, label: string): Part => ({
  name,
  label,
  type: "number",
  min: 0,
  max: 1,
});

const specs: Record<string, Spec> = {
  api_url: text("url", "null", "An https address without a trailing slash, or nothing."),
  booking_window_hours: int(1, 336),
  chat_ai_screening: { kind: "bool" },
  chat_close_days: int(1, 90),
  consent_notice_version: text("text", "refuse", "Letters, digits, dots and dashes, up to 32."),
  count_ignored_intros: { kind: "bool" },
  date_pass_free_genders: { kind: "genders" },
  date_pass_price_paise: { kind: "money" },
  drop_time: text("time", "refuse", "Indian time."),
  drop_weekday: {
    kind: "choice",
    numeric: true,
    options: [1, 2, 3, 4, 5, 6, 7].map((d) => ({ value: String(d), label: weekdayName(d) })),
  },
  emergency_number: text("tel", "refuse", "Digits only, with + if needed."),
  explore_share: { kind: "number", min: 0, max: 1 },
  grievance_officer: contact,
  gst_rate_bps: int(0, 2800),
  gstin: text("text", "empty", "A 15-character GSTIN, or nothing."),
  hard_delete_after_days: int(1, 90),
  inactivity_erase_months: int(6, 36),
  intro_note_max_chars: int(40, 500),
  intro_window_hours: int(12, 168),
  legal_entity_address: text("text", "empty", "Up to 400 characters, or nothing."),
  legal_entity_name: text("text", "empty", "Up to 160 characters, or nothing."),
  host_services: { kind: "fixed", why: "The server reports this; it can't be set here." },
  legal_hosting: text("text", "empty", "Up to 200 characters, or nothing."),
  legal_identity_provider: text("text", "empty", "Up to 200 characters, or nothing."),
  legal_photo_provider: text("text", "empty", "Up to 200 characters, or nothing."),
  maintenance: { kind: "bool" },
  maintenance_message: text("textarea", "null", "Up to 300 characters, or nothing."),
  matching_age_range: {
    kind: "group",
    hint: "Ages 18 to 99.",
    parts: [
      { name: "min", label: "Youngest", type: "int", min: 18, max: 99 },
      { name: "max", label: "Oldest", type: "int", min: 18, max: 99 },
    ],
  },
  max_intros_by_gender: { kind: "group", hint: "0 to 10 each.", parts: gendered(0, 10) },
  max_pairs_per_person: int(1, 10),
  min_app_version: {
    kind: "group",
    hint: "As 1.2.3. Older apps are asked to update.",
    parts: [
      { name: "ios", label: "iPhone", type: "version" },
      { name: "android", label: "Android", type: "version" },
    ],
  },
  // Never under the age every page promises.
  min_join_age: int(21, 60),
  min_mutual_score: { kind: "number", min: 0, max: 1 },
  note_max_chars: int(20, 140),
  note_review_terms: { kind: "words" },
  pause_after_ignored_weeks: int(1, 12),
  payment_hold_minutes: int(15, 1440),
  payments_enabled: { kind: "bool" },
  payments_keys_present: { kind: "fixed", why: "The server reports this; it can't be set here." },
  photo_auto_moderation: { kind: "fixed", why: "Not built: photos are reviewed by staff." },
  privacy_contact: contact,
  safety_phone: text("tel", "null", "Digits only, or nothing."),
  site_url: text("url", "empty", "An https address without a trailing slash, or nothing."),
  slot_hold_hours: int(1, 168),
  sms_daily_cap: int(0, 100000),
  sms_ip_hourly_cap: int(1, 10000),
  sms_member_share_percent: int(0, 90),
  staff_mfa_required: { kind: "bool" },
  store_url: {
    kind: "group",
    hint: "Each an https address, or nothing.",
    parts: [
      { name: "ios", label: "App Store", type: "url", blank: "null" },
      { name: "android", label: "Play Store", type: "url", blank: "null" },
    ],
  },
  support_email: text("email", "empty", "An email address, or nothing."),
  verification_call_window: { kind: "window" },
  verification_mode: {
    kind: "choice",
    numeric: false,
    options: [
      { value: "manual", label: "By video call, with staff" },
      { value: "cashfree", label: "Cashfree" },
      { value: "sandbox", label: "Sandbox (not in production)" },
    ],
  },
  weights: {
    kind: "group",
    hint: "Each 0 to 1. Together they add up to 1.",
    parts: [
      weight("values", "Values"),
      weight("nice_to_haves", "Nice to haves"),
      weight("lifestyle", "Lifestyle"),
      weight("written", "Written answers"),
      weight("taste", "Taste"),
    ],
  },
};

export function specFor(key: string): Spec {
  return Object.hasOwn(specs, key) ? specs[key]! : { kind: "json" };
}

/** Where each setting is listed. One not named here falls under "Other". */
const groups: { title: string; keys: string[] }[] = [
  {
    title: "Needed before launch",
    keys: [
      "site_url",
      "api_url",
      "support_email",
      "grievance_officer",
      "privacy_contact",
      "legal_hosting",
      "legal_identity_provider",
      "legal_photo_provider",
      "store_url",
      "safety_phone",
      "emergency_number",
    ],
  },
  {
    title: "Money",
    keys: [
      "payments_enabled",
      "payments_keys_present",
      "date_pass_price_paise",
      "date_pass_free_genders",
      "payment_hold_minutes",
      "gst_rate_bps",
      "gstin",
      "legal_entity_name",
      "legal_entity_address",
    ],
  },
  {
    title: "Matching and booking",
    keys: [
      "drop_weekday",
      "drop_time",
      "intro_window_hours",
      "intro_note_max_chars",
      "max_intros_by_gender",
      "max_pairs_per_person",
      "matching_age_range",
      "min_mutual_score",
      "explore_share",
      "weights",
      "count_ignored_intros",
      "pause_after_ignored_weeks",
      "booking_window_hours",
      "slot_hold_hours",
    ],
  },
  {
    title: "Joining and identity checks",
    keys: ["min_join_age", "verification_mode", "verification_call_window", "consent_notice_version"],
  },
  {
    title: "Messages and moderation",
    keys: [
      "chat_ai_screening",
      "chat_close_days",
      "note_max_chars",
      "note_review_terms",
      "photo_auto_moderation",
    ],
  },
  {
    title: "Running the service",
    keys: [
      "maintenance",
      "maintenance_message",
      "min_app_version",
      "host_services",
      "staff_mfa_required",
      "sms_daily_cap",
      "sms_ip_hourly_cap",
      "sms_member_share_percent",
      "hard_delete_after_days",
      "inactivity_erase_months",
    ],
  },
];

/** The settings by group, in each group's own order, narrowed to what was searched for. */
export function groupSettings<T extends Pick<Setting, "key" | "description">>(
  settings: T[],
  query = "",
): { title: string; settings: T[] }[] {
  const wanted = query.trim().toLowerCase();
  const found = settings.filter((s) =>
    `${settingName(s.key)} ${s.key} ${s.description}`.toLowerCase().includes(wanted),
  );
  const named = new Set(groups.flatMap((g) => g.keys));
  return [
    ...groups.map((group) => ({
      title: group.title,
      settings: group.keys.flatMap((key) => found.filter((s) => s.key === key)),
    })),
    { title: "Other", settings: found.filter((s) => !named.has(s.key)) },
  ].filter((group) => group.settings.length > 0);
}

/** Names that the key alone doesn't make readable. */
const labels: Readonly<Record<string, string>> = {
  api_url: "API address",
  host_services: "Outside services in use",
  legal_hosting: "Where the data is kept",
  legal_identity_provider: "Who checks identities",
  legal_photo_provider: "Who checks photos",
  site_url: "Website address",
  store_url: "App store addresses",
  staff_mfa_required: "Second sign-in step required for staff",
};

const capitals: Readonly<Record<string, string>> = {
  ai: "AI",
  api: "API",
  gst: "GST",
  gstin: "GSTIN",
  legal_entity_name: "Business name on receipts",
  legal_entity_address: "Business address on receipts",
  ip: "IP",
  sms: "SMS",
  url: "URL",
};

export function settingName(key: string): string {
  if (Object.hasOwn(labels, key)) return labels[key]!;
  const name = words(key)
    .replace(/\bpaise\b/, "")
    .replace(/\bbps\b/, "(basis points)")
    .trim()
    .split(" ")
    .map((word) => capitals[word] ?? word)
    .join(" ");
  return name.charAt(0).toUpperCase() + name.slice(1);
}

const genderNames: Record<string, string> = {
  woman: "Women",
  man: "Men",
  nonbinary: "Nonbinary members",
};

const plain = (value: Json | undefined): string =>
  value === null || value === undefined || value === "" ? "Not set" : String(value);

const serviceNames: Record<string, string> = {
  tunnel: "Cloudflare",
  written_answers: "OpenAI",
  intro_notes: "Anthropic (notes)",
  chat_model: "Anthropic (chat check, when switched on)",
  push: "push notifications",
  email: "Resend",
  error_reports: "Sentry",
  offsite_backup: "online backup storage",
  photo_rekognition: "Amazon Rekognition",
};

/** What the host reports it is set up to use, as the privacy notice will name it. */
function serviceList(services: { [key: string]: Json }): string {
  const used = Object.entries(serviceNames).flatMap(([key, name]) => (services[key] ? [name] : []));
  return [services.sms ? String(services.sms) : "no text message service", ...used].join(", ");
}

/** A value as a person reads it. */
export function shownValue(key: string, value: Json): string {
  const spec = specFor(key);
  if (value === null || value === "") return "Not set";
  if (key === "host_services") return serviceList(value as { [key: string]: Json });
  switch (spec.kind) {
    case "bool":
      return value === true ? "On" : "Off";
    case "money":
      return typeof value === "number" ? rupees(value) : String(value);
    case "choice":
      return spec.options.find((o) => o.value === String(value))?.label ?? String(value);
    case "genders":
      return Array.isArray(value) && value.length > 0
        ? value.map((g) => genderNames[String(g)] ?? String(g)).join(", ")
        : "Nobody";
    case "words":
      return Array.isArray(value) && value.length > 0 ? value.join(", ") : "None";
    case "group": {
      const object = value as { [key: string]: Json };
      return spec.parts.map((p) => `${p.label}: ${plain(object[p.name])}`).join("; ");
    }
    default:
      return typeof value === "object" ? JSON.stringify(value) : String(value);
  }
}

/** What the form's inputs hold for a value, by input name. */
export type Inputs = Record<string, string[]>;

export function inputsFor(spec: Spec, value: Json): Inputs {
  const one = (v: Json | undefined) => [v === null || v === undefined ? "" : String(v)];
  switch (spec.kind) {
    case "money":
      return { value: [typeof value === "number" ? String(value / 100) : ""] };
    case "window": {
      const [from = "", to = ""] = String(value ?? "").split("-");
      return { from: [from], to: [to] };
    }
    case "group": {
      const object = (value ?? {}) as { [key: string]: Json };
      return Object.fromEntries(spec.parts.map((p) => [p.name, one(object[p.name])]));
    }
    case "genders":
      return { value: Array.isArray(value) ? value.map(String) : [] };
    case "words":
      return { value: [Array.isArray(value) ? value.join("\n") : ""] };
    case "json":
      return { value: [JSON.stringify(value, null, 2)] };
    default:
      return { value: one(value) };
  }
}

export type Parsed = { ok: true; value: Json } | { ok: false; error: string; field: string };

const whole = /^\d{1,12}$/;
const decimal = /^(\d{1,6})(\.\d{1,6})?$/;
const version = /^\d{1,4}(\.\d{1,4}){2}$/;

function numberIn(raw: string, min: number, max: number, integer: boolean): number | null {
  if (!(integer ? whole : decimal).test(raw)) return null;
  const n = Number(raw);
  return n >= min && n <= max ? n : null;
}

/** Reads the typed value out of the form. */
export function parseSetting(spec: Spec, all: (name: string) => string[]): Parsed {
  const get = (name: string) => (all(name)[0] ?? "").trim();
  const bad = (error: string, field = "value"): Parsed => ({ ok: false, error, field });
  const good = (value: Json): Parsed => ({ ok: true, value });

  switch (spec.kind) {
    case "bool": {
      const raw = get("value");
      return raw === "true" || raw === "false" ? good(raw === "true") : bad("Choose on or off.");
    }
    case "int": {
      const n = numberIn(get("value"), spec.min, spec.max, true);
      return n === null ? bad(`A whole number from ${spec.min} to ${spec.max}.`) : good(n);
    }
    case "number": {
      const n = numberIn(get("value"), spec.min, spec.max, false);
      return n === null ? bad(`A number from ${spec.min} to ${spec.max}.`) : good(n);
    }
    case "money": {
      const match = /^₹?\s*(\d{1,6})(?:\.(\d{1,2}))?$/.exec(get("value"));
      const paise = match ? Number(match[1]) * 100 + Number((match[2] ?? "").padEnd(2, "0")) : -1;
      return paise === 0 || (paise >= 100 && paise <= 1_000_000)
        ? good(paise)
        : bad("Rupees: 0, or from 1 to 10,000.");
    }
    case "text": {
      const raw = get("value");
      if (raw) return good(raw);
      if (spec.blank === "refuse") return bad("Fill this in.");
      return good(spec.blank === "null" ? null : "");
    }
    case "choice": {
      const raw = get("value");
      if (!spec.options.some((o) => o.value === raw)) return bad("Choose one.");
      return good(spec.numeric ? Number(raw) : raw);
    }
    case "window": {
      const [from, to] = [get("from"), get("to")];
      const time = /^([01]\d|2[0-3]):[0-5]\d$/;
      if (!time.test(from)) return bad("Give both times.", "from");
      if (!time.test(to)) return bad("Give both times.", "to");
      return from < to ? good(`${from}-${to}`) : bad("The first time must be the earlier.", "to");
    }
    case "group": {
      const out: { [key: string]: Json } = {};
      for (const part of spec.parts) {
        const raw = get(part.name);
        if (!raw && part.blank) {
          out[part.name] = part.blank === "null" ? null : "";
          continue;
        }
        if (part.type === "int" || part.type === "number") {
          const n = numberIn(raw, part.min ?? 0, part.max ?? 1e12, part.type === "int");
          if (n === null) {
            return bad(`${part.label}: a number from ${part.min} to ${part.max}.`, part.name);
          }
          out[part.name] = n;
        } else if (!raw || (part.type === "version" && !version.test(raw))) {
          const rule = part.type === "version" ? "as 1.2.3" : "fill this in";
          return bad(`${part.label}: ${rule}.`, part.name);
        } else {
          out[part.name] = raw;
        }
      }
      if (spec.parts.some((p) => p.name === "taste")) {
        const sum = Object.values(out).reduce<number>((total, n) => total + Number(n), 0);
        if (Math.abs(sum - 1) > 0.001) {
          return bad(`They add up to ${Math.round(sum * 1000) / 1000}, not 1.`, spec.parts[0]!.name);
        }
      }
      if (out.min !== undefined && Number(out.min) > Number(out.max)) {
        return bad("The youngest age can't be above the oldest.", "min");
      }
      return good(out);
    }
    case "genders": {
      const chosen = all("value").filter((g) => Object.hasOwn(genderNames, g));
      return good([...new Set(chosen)]);
    }
    case "words": {
      const list = get("value")
        .split(/[\n,]/)
        .map((w) => w.trim().toLowerCase())
        .filter(Boolean);
      const wrong = list.find((w) => !/^[a-z0-9][a-z0-9 ]{0,39}$/.test(w));
      if (wrong) return bad(`Letters, digits and spaces only, up to 40: “${wrong.slice(0, 40)}”.`);
      return list.length > 500 ? bad("Up to 500 words.") : good([...new Set(list)]);
    }
    case "json":
      try {
        return good(JSON.parse(get("value")) as Json);
      } catch {
        return bad("That isn't valid JSON.");
      }
    case "fixed":
      return bad(spec.why);
  }
}

const fewer = (after: Json, before: Json) =>
  typeof after === "number" && typeof before === "number" && after < before;

const ON_BEING_ASKED =
  "Each is told by push, or by text without push. Until they agree the app shows them no introductions, chats, dates or events. Their safety screens stay open.";
const ASKED_AGAIN = `Members who have agreed to the notice are asked to agree again. ${ON_BEING_ASKED} Changing this back does not undo it.`;

/**
 * What saving a risky value will do, in plain words, or null for an ordinary
 * one. `all` is what is saved now, for the settings that depend on others.
 */
export function settingWarning(
  key: string,
  before: Json,
  after: Json,
  all: Readonly<Record<string, Json>> = {},
): string | null {
  switch (key) {
    case "emergency_number":
      return `The app and the website tell someone in danger to ring ${String(after)}. Try it before you save: 112 is India's number for any emergency.`;
    case "safety_phone":
      return after === null || after === ""
        ? "No number for your safety team is shown any more, only the emergency number."
        : `Members, and people following a shared date, are told to ring ${String(after)} when something is wrong. Make sure somebody answers it.`;
    case "site_url":
      return "Links in emails and texts, invite links and shared dates are built from this address. If it doesn't open this website, none of them work: open it yourself before you save.";
    case "api_url":
      return "Links to pictures and to members' data copies are built from this address. If it doesn't reach this server, pictures don't show and downloads fail.";
    case "maintenance":
      return after === true
        ? "Every member's app shows the maintenance screen as soon as it next checks, and nobody can use it until you turn this off. The website and the staff and partner pages keep working."
        : null;
    case "sms_daily_cap":
      if (after === 0) {
        return "No sign-in codes are sent to anyone: nobody who isn't signed in already can get in, new or old.";
      }
      return fewer(after, before)
        ? `Only ${String(after)} sign-in texts may go out in a day. Once they are used, people can't sign in until the next day.`
        : null;
    case "sms_ip_hourly_cap":
      return fewer(after, before)
        ? `More than ${String(after)} codes an hour from one network are refused: a room of people on one Wi-Fi would be turned away.`
        : null;
    case "date_pass_price_paise":
      if (after === 0) {
        return "Dates become free: nobody is asked to pay from now, and dates waiting to be paid for are confirmed. Money already paid stays paid.";
      }
      return `Dates paid from now cost ${rupees(Number(after))}. Passes already paid are not changed.`;
    case "payments_enabled": {
      if (after !== true) {
        return "Dates become free: nobody is asked to pay from now, and dates waiting to be paid for are confirmed. Money already paid stays paid, and refunds still follow the cancellation rules.";
      }
      // A receipt keeps the seller as it was when the money was taken.
      const seller = [all.legal_entity_name, all.legal_entity_address].every((v) => String(v ?? "").trim())
        ? ""
        : "Receipts have no business name or address yet, and one issued like that stays so: set both under Money first. ";
      if (Number(all.date_pass_price_paise ?? 0) === 0) {
        return `${seller}The price is ₹0, so dates stay free until one is set.`;
      }
      return (
        seller +
        (all.payments_keys_present === true
          ? `Members are asked to pay ${rupees(Number(all.date_pass_price_paise ?? 0))} before a date is confirmed.`
          : "The payment keys aren't set, so nobody is charged until they are. From then on members pay before a date is confirmed.")
      );
    }
    case "payment_hold_minutes":
    case "slot_hold_hours":
    case "booking_window_hours":
      return fewer(after, before)
        ? "People get less time to act, so more dates lapse unbooked."
        : null;
    case "drop_weekday":
    case "drop_time":
      return "The weekly run, the cut-off for review, the send and what members are told all follow this from now. A round already waiting moves to the next day whose cut-off is still ahead; a week that has had its round doesn't get a second one.";
    case "min_join_age":
      // Raised, that is: the earlier value is the smaller one.
      return fewer(before, after)
        ? `Anyone under ${String(after)} is refused at their identity check from now. Members already in who are younger stay.`
        : null;
    case "consent_notice_version":
      return `Every member is asked to agree to the notice again. ${ON_BEING_ASKED} Changing it back does not undo it: whoever has agreed since is asked once more.`;
    case "legal_hosting":
    case "legal_identity_provider":
    case "legal_photo_provider":
      return after === ""
        ? "The privacy notice then says this has not been named."
        : `The privacy notice names this. ${ASKED_AGAIN}`;
    case "hard_delete_after_days":
      return fewer(after, before)
        ? `Accounts deleted from now are erased after ${String(after)} days: that is all the time a person has to take it back.`
        : `The privacy notice says how long deleted accounts are kept. ${ASKED_AGAIN}`;
    case "inactivity_erase_months":
      return fewer(after, before)
        ? `Accounts unused for ${String(after)} months are erased. Those already past that get their 48 hours' notice tonight.`
        : `The privacy notice says how long unused accounts are kept. ${ASKED_AGAIN}`;
    case "staff_mfa_required":
      return after === true
        ? "Every member of staff has to set up an authenticator before their next page."
        : "Staff without an authenticator get in with their email link alone.";
    case "verification_mode":
      if (after === "cashfree") return `The privacy notice then names Cashfree. ${ASKED_AGAIN}`;
      return after === "sandbox"
        ? "Identity checks pass without looking at anything. Never with real members."
        : null;
    case "chat_ai_screening": {
      if (after !== true) return null;
      const sent = "Chat messages are sent, without names, to an outside AI service for a second opinion.";
      // The notice names it only once the server has a model to send them to.
      const named = (all.host_services as { chat_model?: boolean } | null | undefined)?.chat_model;
      return named ? `${sent} The privacy notice then names it. ${ASKED_AGAIN}` : sent;
    }
    case "min_app_version":
      return "Android and iPhone apps older than this are stopped at an update screen until they update. Check that version is in the stores first. The web app isn't affected.";
    case "max_intros_by_gender": {
      const none = Object.entries((after ?? {}) as { [gender: string]: Json })
        .filter(([, n]) => n === 0)
        .map(([gender]) => genderNames[gender] ?? gender);
      return none.length > 0 ? `${none.join(" and ")} get no weekly introductions at all.` : null;
    }
    default:
      return null;
  }
}

const flags: Record<string, string> = {
  events_enabled: "Events",
  weekly_matching: "Weekly introductions",
  chat_on_mutual_yes: "Open chat when both say yes",
  pass_via_iap: "Date pass through in-app purchase",
  photos_hidden_until_mutual: "Photos hidden until both say yes",
  show_first_yes_to_other: "Tell the other person about the first yes",
  same_gender_intros: "Same-gender introductions",
};

export function flagName(key: string): string {
  if (Object.hasOwn(flags, key)) return flags[key]!;
  const name = words(key);
  return name.charAt(0).toUpperCase() + name.slice(1);
}

/** One line of the change history, in words. */
export function changeWords(change: Change): { what: string; before: string; after: string } {
  const key = change.key ?? "";
  const onOff = (v: Json) => (v === null || v === undefined ? "Default" : v ? "On" : "Off");
  switch (change.action) {
    case "config_set":
      return {
        what: settingName(key),
        before: shownValue(key, change.before),
        after: shownValue(key, change.after),
      };
    case "flag_set": {
      const [flag = "", city] = key.split("@");
      return {
        what: `${flagName(flag)}${city ? ` in ${city.toUpperCase()}` : ""}`,
        before: onOff(change.before),
        after: onOff(change.after),
      };
    }
    case "city_set":
      return { what: `City ${key.toUpperCase()}`, ...cityChange(change) };
    case "area_saved": {
      const name = (v: Json) => (v as { name?: string } | null)?.name ?? "";
      return { what: "Area", before: name(change.before) || "New", after: name(change.after) };
    }
    case "travel_set": {
      const rows = (change.after as { rows?: number } | null)?.rows ?? 0;
      return { what: "Travel times", before: "", after: `${rows} saved` };
    }
    default:
      return { what: words(change.action), before: "", after: "" };
  }
}

const cityFields: [keyof City, string][] = [
  ["is_open", "open"],
  ["weekly_matching_open", "weekly introductions"],
  ["require_pair_review", "pair review"],
  ["max_male_share", "most men"],
];

/** Only what differs, so the line can be read. */
function cityChange(change: Change): { before: string; after: string } {
  const before = (change.before ?? {}) as Partial<City>;
  const after = (change.after ?? {}) as Partial<City>;
  const differs = cityFields.filter(([k]) => before[k] !== after[k]);
  const side = (city: Partial<City>) =>
    differs
      .map(([k, label]) => {
        const v = city[k];
        return typeof v === "number" ? `${label} ${Math.round(v * 100)}%` : `${label} ${v ? "on" : "off"}`;
      })
      .join(", ");
  return { before: side(before), after: side(after) };
}

/** A percentage typed for the share of men, as the database keeps it. */
export function shareFrom(percentText: string): number | null {
  const n = numberIn(percentText.trim(), 0, 100, false);
  return n === null ? null : Math.round(n * 10) / 1000;
}

const messages: ErrorTable = {
  unknown_key: "No such setting.",
  not_supported: "That can't be set here.",
  invalid_value: "That value isn't allowed.",
  mfa_needed:
    "Set up your own authenticator and sign in with its code first, then turn this on. Otherwise nobody could get in.",
  nothing_changed: "Nothing is different from what is saved.",
};

export function configError(code: unknown): string | null {
  return errorText(messages, code);
}

const notices: Record<string, string> = {
  saved: "Saved. It takes effect at once.",
  flag: "Switch saved.",
  city: "City saved.",
  area: "Area saved.",
  travel: "Travel times saved.",
};

export function configNotice(code: unknown): string | null {
  return typeof code === "string" && Object.hasOwn(notices, code) ? notices[code]! : null;
}

export type HostFacts = {
  /** This site is part of a `mila` install. */
  onHost: boolean;
  /** The contacts the host was given, which the site was built with. */
  supportEmail?: string | undefined;
  privacyEmail?: string | undefined;
  grievanceEmail?: string | undefined;
  /** The business the legal pages name, which receipts name too. */
  legalName?: string | undefined;
  legalAddress?: string | undefined;
};

const set = (names: string) => `Change it on the host: sudo mila config set ${names}.`;

/**
 * Where to change a setting that the host decides, or null when the owner can
 * change it here. `mila` writes these again at every start
 * (deploy/lib/database.sh), so a change made here would be undone.
 */
export function hostManaged(key: string, host: HostFacts): string | null {
  if (!host.onHost) return null;
  switch (key) {
    case "site_url":
    case "api_url":
      return "It follows the host's domain names: change them in /etc/mila/.env, then run sudo mila setup.";
    case "staff_mfa_required":
      return "The host requires it on every install but a test one.";
    case "support_email":
      return host.supportEmail ? set("SUPPORT_EMAIL") : null;
    case "privacy_contact":
      return host.privacyEmail ? set("PRIVACY_EMAIL (and PRIVACY_NAME)") : null;
    case "grievance_officer":
      return host.grievanceEmail ? set("GRIEVANCE_EMAIL (and GRIEVANCE_NAME)") : null;
    case "legal_entity_name":
      return host.legalName ? set("LEGAL_ENTITY_NAME") : null;
    case "legal_entity_address":
      return host.legalAddress ? set("LEGAL_ENTITY_ADDRESS") : null;
    case "legal_hosting":
      return set("LEGAL_HOSTING");
    case "legal_identity_provider":
      return set("LEGAL_IDENTITY_PROVIDER");
    case "legal_photo_provider":
      return set("LEGAL_PHOTO_PROVIDER");
    default:
      return null;
  }
}

/** The host may name an identity provider too, which the site can't see. */
export function hostNote(key: string, host: HostFacts): string | null {
  return host.onHost && key === "verification_mode"
    ? "If the host names a provider (VERIFICATION_PROVIDER), it is put back at every start."
    : null;
}

/** What `admin_travel_status` says about a city's travel times. */
export type TravelStatus = {
  last: { at: string; source: "google" | "ola"; saved: number; missed: number; failed: boolean } | null;
  /** Pairs by where their time came from. */
  pairs: Partial<Record<"estimate" | "staff" | "google" | "ola", number>>;
};

const providers = { google: "Google Routes", ola: "Ola Maps" } as const;

/** Where a city's times come from, in a sentence or two. All of them are estimates. */
export function travelWords(status: TravelStatus, when: (iso: string) => string): string {
  const { pairs, last } = status;
  const guessed = pairs.estimate ?? 0;
  const imported = (pairs.google ?? 0) + (pairs.ola ?? 0);
  const typed = pairs.staff ?? 0;
  const said = [
    imported > 0 && last
      ? `${imported} are typical weekend drives from ${providers[last.source]}, last asked ${when(last.at)}.`
      : null,
    guessed > 0 ? `${guessed} are guesses from the straight line.` : null,
    typed > 0 ? `${typed} were typed here and are left as they are.` : null,
    last?.failed ? "The last import failed." : null,
  ];
  return ["All travel times are estimates.", ...said.filter(Boolean)].join(" ");
}
