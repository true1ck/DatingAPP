/**
 * Errors sent to Sentry when SENTRY_DSN is set (plan section 19): the kind of
 * error, its message scrubbed of anything that may be a person's, and where in
 * the code it happened. No request, no headers, no cookies, no user. Server
 * only: browsers post to /report-error, so the key and the rules stay here.
 *
 * The same rules as supabase/functions/_shared/report.ts.
 */

export function scrub(text: string): string {
  return text
    // Database errors carry the row's values on the lines after the first.
    .split("\n")[0]!
    .replace(/[\w.+-]+@[\w-]+(?:\.[\w-]+)*/g, "[address]")
    .replace(/\beyJ[\w-]+\.[\w-]+\.[\w-]+/g, "[token]")
    .replace(/\b(Bearer|Basic)\s+\S+/gi, "$1 [token]")
    .replace(/\b(?:sk|rk|rzp|sb_secret|sb_publishable|whsec)[-_][\w-]{6,}/g, "[key]")
    .replace(/\?[^\s"'`]+/g, "?[query]")
    .replace(/\(([^()]*)\)=\(([^()]*)\)/g, "($1)=([value])")
    .replace(/"[^"]*"|'[^']*'|`[^`]*`|“[^”]*”/g, "[text]")
    // A quote with no end: what follows may be someone's words.
    .replace(/["`“].*$/, "[text]")
    .replace(/(?<![\w-])\+?\d(?:[ -]?\d){9,14}(?![\w-])/g, "[phone]")
    .replace(/(?<![\w-])\d{6,}(?![\w-])/g, "[number]")
    .slice(0, 300);
}

/** Codes and ids in an address name a person or an invite. */
export function maskPath(path: string): string {
  return path
    .split(/[?#]/)[0]!
    .replace(/^\/(s|i|p|e|intro|d)\/[^/]+/, "/$1/[code]")
    .replace(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/gi, "[id]")
    .slice(0, 100);
}

type Frame = { function?: string; filename: string; lineno: number; colno: number };

/** A stack as Sentry reads it: oldest call first. */
export function frames(stack: string): Frame[] {
  const found: Frame[] = [];
  for (const line of stack.split("\n").slice(0, 60)) {
    // "at fn (file:1:2)" in Chrome and Node; "fn@file:1:2" elsewhere.
    const match =
      /^\s*at (?:async )?(?:(.+?) \()?([^()]+?):(\d+):(\d+)\)?$/.exec(line) ??
      /^([^@\s]*)@(.+?):(\d+):(\d+)$/.exec(line);
    if (!match) continue;
    found.push({
      ...(match[1] ? { function: match[1].slice(0, 100) } : {}),
      filename: match[2]!
        .replace(/\?.*$/, "")
        // Neither the machine's folders nor the site's address.
        .replace(/^.*?\/(?=apps\/web\/|_next\/|\.next\/|node_modules\/)/, "")
        .slice(0, 200),
      lineno: Number(match[3]),
      colno: Number(match[4]),
    });
  }
  return found.reverse().slice(-50);
}

export function parseDsn(dsn: string): { url: string; key: string } | null {
  try {
    const parsed = new URL(dsn);
    const path = parsed.pathname.split("/").filter(Boolean);
    const project = path.pop();
    if (!parsed.username || !project || !/^https?:$/.test(parsed.protocol)) return null;
    const prefix = path.length > 0 ? `/${path.join("/")}` : "";
    return {
      url: `${parsed.protocol}//${parsed.host}${prefix}/api/${project}/envelope/`,
      key: parsed.username,
    };
  } catch {
    return null;
  }
}

/** So many a minute: a broken loop, or someone posting nonsense, stops there. */
export function limiter(perMinute: number) {
  let start = 0;
  let used = 0;
  return (now: number = Date.now()): boolean => {
    if (now - start >= 60_000 || now < start) {
      start = now;
      used = 0;
    }
    if (used >= perMinute) return false;
    used += 1;
    return true;
  };
}

export type Reported = { type: string; message: string; stack: string };

export function reported(error: unknown): Reported {
  return error instanceof Error
    ? { type: error.name, message: error.message, stack: error.stack ?? "" }
    : { type: typeof error, message: "", stack: "" };
}

// Apart, so that what browsers post can't use up the server's own.
const server = limiter(30);
export const browser = limiter(30);

export async function sendReport(
  error: Reported,
  tags: { service: "web" | "web-browser"; function: string },
  options: {
    dsn?: string;
    fetch?: typeof fetch;
    allow?: (now?: number) => boolean;
    now?: number;
  } = {},
): Promise<boolean> {
  const dsn = options.dsn ?? process.env.SENTRY_DSN;
  const target = dsn ? parseDsn(dsn) : null;
  const now = options.now ?? Date.now();
  if (!target || !(options.allow ?? server)(now)) return false;
  const id = crypto.randomUUID().replaceAll("-", "");
  const event = {
    event_id: id,
    timestamp: now / 1000,
    platform: "javascript",
    level: "error",
    environment: "production",
    tags,
    exception: {
      values: [
        {
          type: scrub(error.type).slice(0, 100),
          value: scrub(error.message),
          stacktrace: { frames: frames(error.stack) },
        },
      ],
    },
  };
  const body = `${JSON.stringify({ event_id: id, sent_at: new Date(now).toISOString() })}\n${JSON.stringify({ type: "event" })}\n${JSON.stringify(event)}\n`;
  try {
    const response = await (options.fetch ?? fetch)(target.url, {
      method: "POST",
      headers: {
        "content-type": "application/x-sentry-envelope",
        "x-sentry-auth": `Sentry sentry_version=7, sentry_client=mila/1, sentry_key=${target.key}`,
      },
      body,
      cache: "no-store",
      signal: AbortSignal.timeout(3000),
    });
    await response.body?.cancel();
    return true;
  } catch {
    console.error("error report failed");
    return false;
  }
}
