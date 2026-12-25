// A member's copy of what is held about them, as a page they can open and read
// on any phone. The same data is inside it as JSON, for moving it elsewhere.

export interface Picture {
  type: string;
  bytes: Uint8Array;
}

const SECTIONS: Record<string, string> = {
  account: "Your account",
  profile: "Your profile",
  worked_out_about_you: "What we have worked out about you",
  photos: "Your photos",
  prompt_answers: "Your profile answers",
  interview_answers: "Your interview answers",
  preferences: "What matters to you",
  consents: "What you agreed to",
  identity_checks: "Identity checks",
  selfie_checks: "New selfies we asked for",
  date_cancellations: "Dates you cancelled",
  face_kept_after_ban: "Kept because the account was banned",
  devices: "Your devices",
  notification_settings: "Notification settings",
  notifications: "Messages we sent you",
  introductions: "Introductions",
  dates: "Dates",
  cafe_record: "What cafés told us about your dates",
  messages_you_sent: "Chat messages you sent",
  people_you_blocked: "People you blocked",
  reports_you_made: "Reports you made",
  events: "Events",
  communities: "Communities",
  invites_you_made: "Invites you made",
  waiting_list: "Waiting list",
  payments: "Payments",
  messages_to_support: "Messages to us",
  data_requests: "Your requests about your data",
};

// Where the field's own name would not say enough.
const LABELS: Record<string, string> = {
  id: "Account number",
  at: "When",
  for: "For",
  kind: "Type",
  amount_paise: "Amount",
  height_cm: "Height in cm",
  identity_document_last_4: "Last 4 characters of your ID document",
  answer: "Answer",
  words: "What it said",
  was_there: "Were you there",
  you_came: "The café says you came",
};

// Fields whose value is one of a fixed list of codes. Everything else is shown
// exactly as it is, so that nothing a person wrote is reworded.
const CODES = new Set([
  "state",
  "status",
  "review",
  "kind",
  "channel",
  "purpose",
  "for",
  "category",
  "about",
  "importance",
  "gender",
  "interested_in",
  "intent",
  "diet",
  "smoking",
  "drinking",
  "wants_children",
  "platform",
  "provider",
  "result",
  "document",
  "gender_on_document",
  "failure_reason",
  "reason",
  "reason_for_passing",
  "source",
  "no_show",
  "topic",
]);

// Our own names for things, where taking the underscores out would still leave
// one, by the part of the copy and the field. The data inside keeps the codes.
const WORDS: Record<string, Record<string, string>> = {
  "account.state": {
    new: "Just started",
    phone_verified: "Number confirmed",
    id_verified: "Identity checked",
    interview_done: "Questions answered",
    profile_submitted: "Profile sent to be checked",
    rejected: "Profile not accepted",
  },
  "profile.intent": {
    serious: "Looking for something serious",
    marriage_1_2y: "Marriage in 1 to 2 years",
    marriage_open: "Open to marriage",
    not_sure: "Still figuring it out",
  },
  "profile.diet": { veg: "Vegetarian", non_veg: "Non-vegetarian" },
  "profile.wants_children": { open: "Open to children" },
  "preferences.about": { travel_minutes: "Travel time" },
  "preferences.importance": { must: "A must", nice: "Nice to have", none: "Does not matter" },
  "consents.purpose": { core_service: "Running the service" },
  "identity_checks.provider": { manual: "Video call", sandbox: "Test check" },
  "identity_checks.document": { pan: "PAN" },
  "identity_checks.failure_reason": {
    face_mismatch: "The selfie did not match",
    underage: "Under the age limit",
  },
  "devices.platform": { ios: "iOS" },
  "notifications.channel": {
    push: "App notification",
    sms: "Text message",
    email: "Email",
    in_app: "In the app",
  },
  "notifications.kind": {
    account_closed_age: "Your account was closed for age",
    account_erase_notice: "Your account was due to be erased",
    account_restored: "Your account is active again",
    account_suspended: "Your account was suspended",
    action_needed: "Something needed you",
    booking_due: "A held time was about to be released",
    booking_expired: "The time to book ran out",
    booking_lapsed: "A held time ran out",
    cafe_date_booked: "A date booked at your café",
    cafe_date_cancelled: "A date at your café cancelled",
    cafe_event_listed: "An event listed at your café",
    cafe_event_moved: "An event at your café moved",
    cafe_event_off: "An event at your café called off",
    call_missed: "We tried to ring you",
    checkin_due: "Check in on your date",
    checkin_followup: "Check in on your date, again",
    date_answer: "Your answer about a date was needed",
    date_booked: "A date booked",
    date_cancelled: "A date cancelled",
    date_changed: "A date time called off",
    date_review: "How did your date go?",
    date_reminder: "A reminder of your date",
    date_set: "Your date's time and place",
    email_code: "A code to confirm your email address",
    event_approved: "Your event approved",
    event_cancelled: "An event cancelled",
    event_cancelled_by_staff: "We cancelled your event",
    event_change_approved: "Changes to your event approved",
    event_change_refused: "Changes to your event not approved",
    event_changed: "An event changed",
    event_changes_needed: "Your event needed a change",
    event_edited_by_staff: "We edited your event",
    event_match: "An introduction from an event",
    event_reminder: "A reminder of an event",
    event_spot: "A place at an event",
    export_ready: "Your copy of your data was ready",
    feedback_due: "How did your date go?",
    intro_mutual: "You both said yes",
    intro_reminder: "An introduction was about to close",
    intro_waiting: "An introduction was waiting for you",
    meet_again: "You both wanted to meet again",
    message_waiting: "A chat message was waiting",
    musts_too_narrow: "Your must-haves were very narrow",
    new_message: "A new chat message",
    no_show_checking: "We were checking a missed date",
    no_show_claim: "We asked for your side of a date",
    no_show_confirmed: "A date the other person didn't make",
    no_show_penalty: "A date marked as missed",
    no_strong_match: "No introduction that week",
    notice_changed: "The privacy notice changed",
    paused_for_inactivity: "Introductions paused",
    payment_due: "A date to pay for",
    payment_receipt: "A receipt",
    payment_refunded: "A refund",
    photo_rejected: "A photo to change",
    pick_time: "A date needed a time",
    picks_open: "Picks open after an event",
    plans_closed: "An introduction closed",
    profile_approved: "Your profile approved",
    profile_changes: "Changes to your profile",
    prompt_rejected: "An answer to change",
    report_update: "News of your report",
    slot_held: "A time picked for your date",
    slot_released: "A held time released",
    slots_ready: "Date times ready",
    staff_message: "A message from our team",
    verification_failed: "Your identity check did not pass",
    verified: "Your identity check passed",
    waitlist_admitted: "Your turn to join",
    weekly_drop: "A new introduction",
  },
  "your_answer.answer": { yes: "Yes", pass: "Passed" },
  "your_answer.reason_for_passing": { prefer_not: "Preferred not to say" },
  "dates.status": {
    pending_slot: "Waiting for a time",
    pending_payment: "Waiting for payment",
    no_show: "Marked as missed",
  },
  "check_ins.answer": { all_good: "All good", left: "I left", need_help: "Asked for help" },
  "your_feedback.meet_again": { yes: "Yes", no: "No", not_sure: "Not sure" },
  "your_feedback.matched_profile": { yes: "Yes", no: "No", mostly: "Mostly" },
  "reports_you_made.about": { intro: "Introduction" },
  "reports_you_made.status": { actioned: "Acted on", dismissed: "Closed" },
  "events.status": { waitlisted: "On the waiting list" },
  "waiting_list.source": { organic: "You joined it yourself" },
  "payments.status": {
    created: "Not paid",
    authorized: "Being confirmed",
    captured: "Paid",
    partially_refunded: "Partly refunded",
  },
  "refunds.status": { pending: "On its way", processed: "Sent" },
  "refunds.reason": {
    cancelled: "The date was cancelled",
    no_show: "The date was missed",
    venue_cancelled: "The café cancelled",
    support: "Given by our team",
    cancelled_by_other: "The other person cancelled",
    late_payment: "The payment arrived too late",
    duplicate_payment: "Paid twice",
  },
  "data_requests.kind": { export: "A copy of your data", delete: "Deleting your account" },
  "data_requests.status": { pending: "Waiting", processing: "In progress" },
};

const moment = new Intl.DateTimeFormat("en-GB", {
  timeZone: "Asia/Kolkata",
  day: "numeric",
  month: "short",
  year: "numeric",
  hour: "numeric",
  minute: "2-digit",
  hour12: true,
});
const day = new Intl.DateTimeFormat("en-GB", {
  timeZone: "UTC",
  day: "numeric",
  month: "short",
  year: "numeric",
});

// The fields the database writes dates into, and the two shapes it writes.
const DATE_KEYS = /^(at|date_of_birth)$|_(at|on|until|since|date)$/;
const DATE_ONLY = /^\d{4}-\d{2}-\d{2}$/;
const DATE_TIME = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}(:?\d{2})?)?$/;

/**
 * A date in words, or null for anything else. What a person wrote may look like
 * one, even an impossible one: it stays as they wrote it.
 */
function dated(key: string, text: string): string | null {
  if (!DATE_KEYS.test(key)) return null;
  if (DATE_ONLY.test(text)) {
    const date = new Date(`${text}T00:00:00Z`);
    return !Number.isNaN(date.getTime()) && date.toISOString().startsWith(text)
      ? day.format(date)
      : null;
  }
  if (!DATE_TIME.test(text)) return null;
  const time = new Date(text);
  return Number.isNaN(time.getTime()) ? null : moment.format(time);
}

const escape = (text: string) =>
  text.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;").replaceAll("'", "&#39;");

const sentence = (words: string) => words.charAt(0).toUpperCase() + words.slice(1);

function label(key: string): string {
  return LABELS[key] ?? sentence(key.replace(/_paise$/, "").replaceAll("_", " "));
}

// The words the member picked from, for the answers kept as 1 to 5.
const AGREEMENT = ["Strongly disagree", "Disagree", "In between", "Agree", "Strongly agree"];

// Questions a member may leave unanswered: "None" would read as an answer.
const ASKED = new Set([
  "diet",
  "smoking",
  "drinking",
  "religion",
  "has_children",
  "wants_children",
]);

/** `part` is the name of what holds the field. */
function scalar(key: string, value: unknown, part = ""): string {
  if (value === null || value === undefined || value === "") {
    return ASKED.has(key) ? "Not answered" : "None";
  }
  if (typeof value === "boolean") return value ? "Yes" : "No";
  if (typeof value === "number") {
    if (part === "interview_answers" && key === "answer") return AGREEMENT[value - 1] ?? "None";
    return key.endsWith("_paise")
      ? `₹${(value / 100).toLocaleString("en-IN")}`
      : String(Math.round(value * 100) / 100);
  }
  const text = String(value);
  const words = WORDS[`${part}.${key}`];
  if (words && Object.hasOwn(words, text)) return words[text];
  return dated(key, text) ?? (CODES.has(key) ? sentence(text.replaceAll("_", " ")) : text);
}

function render(key: string, value: unknown, part = ""): string {
  if (Array.isArray(value)) {
    if (value.length === 0) return "<p>None</p>";
    if (value.every((item) => item === null || typeof item !== "object")) {
      return `<p>${escape(value.map((item) => scalar(key, item, part)).join(", "))}</p>`;
    }
    return value.map((item) => `<div class="card">${render(key, item, part)}</div>`).join("");
  }
  if (value !== null && typeof value === "object") {
    const rows = Object.entries(value).map(([name, inner]) =>
      `<dt>${escape(label(name))}</dt><dd>${render(name, inner, key)}</dd>`
    );
    return `<dl>${rows.join("")}</dl>`;
  }
  return escape(scalar(key, value, part));
}

function base64(bytes: Uint8Array): string {
  let text = "";
  for (let i = 0; i < bytes.length; i += 0x8000) {
    text += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  }
  return btoa(text);
}

/** `pictures` are the member's photos in the order of `data.photos`. */
export function page(data: Record<string, unknown>, pictures: (Picture | null)[]): string {
  const sections = Object.entries(SECTIONS)
    .filter(([key]) => key in data)
    .map(([key, title]) => {
      const images = key === "photos"
        ? pictures.map((picture, i) =>
          picture && /^image\/[a-z+.-]+$/.test(picture.type)
            ? `<img alt="Photo ${i + 1}" src="data:${picture.type};base64,${
              base64(picture.bytes)
            }">`
            : ""
        ).join("")
        : "";
      const value = data[key];
      const body = value === null || value === undefined ? "<p>None</p>" : render(key, value);
      return `<h2>${escape(title)}</h2>${images}${body}`;
    });
  // "<" would end the script element early.
  const json = JSON.stringify(data).replaceAll("<", "\\u003c");
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Your Mila data</title>
<style>
:root { color-scheme: light dark; }
body { font: 16px/1.5 system-ui, sans-serif; max-width: 40rem; margin: 0 auto; padding: 1rem; overflow-wrap: anywhere; }
h2 { font-size: 1.15rem; margin: 2rem 0 .5rem; border-bottom: 1px solid #8886; }
dl { margin: 0; }
dt { font-size: .85rem; opacity: .7; margin-top: .5rem; }
dd { margin: 0; white-space: pre-wrap; }
.card { border: 1px solid #8886; border-radius: .5rem; padding: .25rem .75rem .75rem; margin: .5rem 0; }
img { max-width: 100%; height: auto; max-height: 24rem; margin: 0 .5rem .5rem 0; }
</style>
</head>
<body>
<h1>Your Mila data</h1>
<p>Made on ${escape(scalar("generated_at", data.generated_at))}. Times are Indian Standard Time.</p>
<p>${escape(String(data.about_this_file ?? ""))}</p>
${sections.join("\n")}
<script type="application/json" id="data">${json}</script>
</body>
</html>
`;
}
