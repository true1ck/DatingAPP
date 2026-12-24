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
  devices: "Your devices",
  notification_settings: "Notification settings",
  notifications: "Messages we sent you",
  introductions: "Introductions",
  dates: "Dates",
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

function scalar(key: string, value: unknown): string {
  if (value === null || value === undefined || value === "") return "None";
  if (typeof value === "boolean") return value ? "Yes" : "No";
  if (typeof value === "number") {
    return key.endsWith("_paise")
      ? `₹${(value / 100).toLocaleString("en-IN")}`
      : String(Math.round(value * 100) / 100);
  }
  const text = String(value);
  return dated(key, text) ?? (CODES.has(key) ? sentence(text.replaceAll("_", " ")) : text);
}

function render(key: string, value: unknown): string {
  if (Array.isArray(value)) {
    if (value.length === 0) return "<p>None</p>";
    if (value.every((item) => item === null || typeof item !== "object")) {
      return `<p>${escape(value.map((item) => scalar(key, item)).join(", "))}</p>`;
    }
    return value.map((item) => `<div class="card">${render(key, item)}</div>`).join("");
  }
  if (value !== null && typeof value === "object") {
    const rows = Object.entries(value).map(([name, inner]) =>
      `<dt>${escape(label(name))}</dt><dd>${render(name, inner)}</dd>`
    );
    return `<dl>${rows.join("")}</dl>`;
  }
  return escape(scalar(key, value));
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
