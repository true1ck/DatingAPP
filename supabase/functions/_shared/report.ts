// Errors sent to Sentry when SENTRY_DSN is set (plan section 19): the kind of
// error, its message scrubbed of phone numbers, addresses, secrets and anything
// quoted, and where in the code it happened. Nothing else: no request, no
// headers, no body, no user. A plain HTTP call, so no SDK adds more.

import { type Env, isProduction, processEnv } from "./stage.ts";

declare const EdgeRuntime: { waitUntil?(work: Promise<unknown>): void } | undefined;

/** Words that may carry someone's data are taken out; scrub_cases.json lists what. */
export function scrub(text: string): string {
  return text
    // Database errors carry the row's values on the lines after the first.
    .split("\n")[0]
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

interface Frame {
  function?: string;
  filename: string;
  lineno: number;
  colno: number;
}

/** A stack as Sentry reads it: oldest call first. */
export function frames(stack: string | undefined): Frame[] {
  const found: Frame[] = [];
  for (const line of (stack ?? "").split("\n")) {
    const match = /^\s*at (?:async )?(?:(.+?) \()?([^()]+?):(\d+):(\d+)\)?$/.exec(line);
    if (!match) continue;
    found.push({
      ...(match[1] ? { function: match[1] } : {}),
      // From the functions folder down; no query strings.
      filename: match[2].replace(/\?.*$/, "").replace(/^.*?\/functions\//, ""),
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

/** A broken loop must not send thousands: 30 a minute from one worker. */
const LIMIT = 30;
let windowStart = 0;
let sentInWindow = 0;

export function resetLimit(): void {
  windowStart = 0;
  sentInWindow = 0;
}

async function send(
  error: unknown,
  where: string,
  env: Env,
  fetchFn: typeof fetch,
  now: number,
): Promise<void> {
  const dsn = env("SENTRY_DSN");
  if (!dsn) return;
  const target = parseDsn(dsn);
  if (!target || (isProduction(env) && !target.url.startsWith("https:"))) return;
  if (now - windowStart >= 60_000 || now < windowStart) {
    windowStart = now;
    sentInWindow = 0;
  }
  if (sentInWindow >= LIMIT) return;
  sentInWindow++;

  const type = error instanceof Error ? error.name : typeof error;
  const message = error instanceof Error ? error.message : "";
  const id = crypto.randomUUID().replaceAll("-", "");
  const event = {
    event_id: id,
    timestamp: now / 1000,
    platform: "javascript",
    level: "error",
    environment: env("MILA_ENV") || "production",
    tags: { service: "functions", function: where },
    exception: {
      values: [{
        type,
        value: scrub(message),
        stacktrace: { frames: frames(error instanceof Error ? error.stack : undefined) },
      }],
    },
  };
  const envelope = `${JSON.stringify({ event_id: id, sent_at: new Date(now).toISOString() })}\n` +
    `${JSON.stringify({ type: "event" })}\n${JSON.stringify(event)}\n`;
  const response = await fetchFn(target.url, {
    method: "POST",
    headers: {
      "content-type": "application/x-sentry-envelope",
      "x-sentry-auth": `Sentry sentry_version=7, sentry_client=mila/1, sentry_key=${target.key}`,
    },
    body: envelope,
    signal: AbortSignal.timeout(3000),
  });
  await response.body?.cancel();
}

/** Reports an error without making anyone wait for it, and never throws. */
export function reportError(
  error: unknown,
  where: string,
  env: Env = processEnv,
  fetchFn: typeof fetch = fetch,
  now = Date.now(),
): Promise<void> {
  const work = send(error, where, env, fetchFn, now).catch(() => {
    console.error("error_report_failed");
  });
  // Keeps the worker alive until it has gone.
  if (typeof EdgeRuntime !== "undefined") EdgeRuntime?.waitUntil?.(work);
  return work;
}

// What nothing caught: the runtime still handles it as before.
addEventListener("unhandledrejection", (event) => {
  reportError((event as PromiseRejectionEvent).reason, "unhandled");
});
addEventListener("error", (event) => {
  reportError((event as ErrorEvent).error, "uncaught");
});
