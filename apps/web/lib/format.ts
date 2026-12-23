// Times are shown in Indian time everywhere, whatever the server or browser says.
const zone = "Asia/Kolkata";

const dateTime = new Intl.DateTimeFormat("en-IN", {
  timeZone: zone,
  weekday: "short",
  day: "numeric",
  month: "short",
  hour: "numeric",
  minute: "2-digit",
  hour12: true,
});
const longDate = new Intl.DateTimeFormat("en-IN", {
  timeZone: zone,
  weekday: "long",
  day: "numeric",
  month: "long",
});

const parts = (format: Intl.DateTimeFormat, date: Date) =>
  Object.fromEntries(format.formatToParts(date).map((p) => [p.type, p.value]));

const time = new Intl.DateTimeFormat("en-IN", {
  timeZone: zone,
  hour: "numeric",
  minute: "2-digit",
  hour12: true,
});

/** "11:05 PM" */
export function formatTime(iso: string): string {
  const p = parts(time, new Date(iso));
  return `${p.hour}:${p.minute} ${p.dayPeriod!.toUpperCase()}`;
}

/** "Wed 23 Dec, 11:05 PM" */
export function formatDateTime(iso: string): string {
  const p = parts(dateTime, new Date(iso));
  return `${p.weekday} ${p.day} ${p.month}, ${p.hour}:${p.minute} ${p.dayPeriod!.toUpperCase()}`;
}

/** "Thursday 24 December", from a timestamp or a plain date. */
export function formatDate(value: string): string {
  // Noon keeps a plain date on its own day in any zone.
  const date = new Date(value.length === 10 ? `${value}T12:00:00+05:30` : value);
  const p = parts(longDate, date);
  return `${p.weekday} ${p.day} ${p.month}`;
}

/** "8 PM" or "7:30 PM" from "20:00". */
export function formatClock(time: string): string {
  const match = /^(\d{1,2}):(\d{2})$/.exec(time);
  if (!match) return time;
  const [hour, minute] = [Number(match[1]), match[2]!];
  const short = hour % 12 === 0 ? 12 : hour % 12;
  return `${short}${minute === "00" ? "" : `:${minute}`} ${hour < 12 ? "AM" : "PM"}`;
}

/** Day of the week by ISO number: 1 is Monday. */
export function weekdayName(isoDay: number): string {
  const names = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"];
  return names[isoDay - 1] ?? "Thursday";
}

/** How long something has been waiting, in the largest whole unit. */
export function waitingFor(since: string, now: Date = new Date()): string {
  const minutes = Math.max(0, Math.floor((now.getTime() - new Date(since).getTime()) / 60000));
  if (minutes < 60) return `${minutes} min`;
  if (minutes < 48 * 60) return `${Math.floor(minutes / 60)} h`;
  return `${Math.floor(minutes / 1440)} days`;
}

/** "₹399" or "₹399.50" from paise. */
export function rupees(paise: number): string {
  return new Intl.NumberFormat("en-IN", {
    style: "currency",
    currency: "INR",
    minimumFractionDigits: paise % 100 === 0 ? 0 : 2,
  }).format(paise / 100);
}

export function fileSize(bytes: number): string {
  return `${(bytes / 1_000_000).toFixed(1)} MB`;
}

/** "nice_to_haves" reads as "nice to haves". */
export function words(value: string): string {
  return value.replaceAll("_", " ");
}
