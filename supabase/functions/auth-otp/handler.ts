// Sign-in code requests from outside. The proxy sends /auth/v1/otp here (deploy/).
//
// A request that doesn't want an account created (create_user: false), and any
// request by email, gets the same answer at once, whoever it names: Auth is
// asked afterwards. For the next hour, as long as a number's allowance of codes
// lasts, a request that would create an account for it is answered the same way,
// and still passed on: otherwise what the quiet requests used up would show.
//
// Otherwise the member app, which asks with create_user true, gets Auth's own
// answer.
//
// The limits on codes are counted by the SMS hook, which Auth doesn't call for a
// number without an account when none is wanted. Such a request is counted here
// instead, or what is left of a limit would show which numbers have one.
//
// Auth is sent a body made here, holding nothing of the caller's that it would
// use only for one kind of number, and no answer goes before ANSWER_MS: making
// an account takes Auth longer than texting one that exists.
import { INDIAN_MOBILE } from "../_shared/code_requests.ts";
import { corsHeaders } from "../_shared/http.ts";
import { reportError } from "../_shared/report.ts";

export interface OtpDeps {
  /** Auth's endpoint, reached directly and not through the proxy. */
  authUrl: string;
  /** Counts a use of `key` unless `limit` were counted in the last window. */
  attempt(key: string, limit: number, windowSeconds: number): Promise<boolean>;
  /** Uncounts the use just counted. */
  giveBack(key: string): Promise<void>;
  /** Counts a request that texts nobody, as the SMS hook counts one that does. */
  countSilent(phoneE164: string, ipAddress: string | null): Promise<void>;
  /** Keeps numbers out of the database. */
  hash(value: string): Promise<string>;
  fetch: typeof fetch;
  /** Lets work finish after the answer has gone. */
  later(work: Promise<unknown>): void;
  /** Resolves after `ms`. */
  wait(ms: number): Promise<void>;
}

/** No request is answered sooner than this after it arrives. */
export const ANSWER_MS = 1000;

/** More than any sign-in form sends, a captcha token included. */
const MAX_BODY_BYTES = 8 * 1024;

/** How long a number stays marked: the window of its allowance of codes. */
const MARK_SECONDS = 3600;

/** Notes that a number was asked about without an account being wanted. */
const mark = (key: string, deps: OtpDeps) => deps.attempt(key, 1_000_000, MARK_SECONDS);

/** Whether it was, within MARK_SECONDS. */
async function marked(key: string, deps: OtpDeps): Promise<boolean> {
  // A limit of one refuses a marked number. Otherwise the try is given back.
  if (!(await deps.attempt(key, 1, MARK_SECONDS))) return true;
  await deps.giveBack(key);
  return false;
}

/** Only these reach Auth, under exactly these names. */
const TEXT = ["email", "phone", "code_challenge", "code_challenge_method"] as const;

const HEADERS = [
  "apikey",
  "authorization",
  "x-client-info",
  "x-supabase-api-version",
  "user-agent",
  "x-mila-client-ip",
  "x-forwarded-for",
];

const cors: Record<string, string> = {
  ...corsHeaders,
  "access-control-allow-headers":
    "authorization, x-client-info, apikey, content-type, x-supabase-api-version",
  "access-control-expose-headers": "x-supabase-api-version",
};

// Auth's own error shape, so the client libraries read it like any other.
function authError(status: number, code: string, msg: string): Response {
  return new Response(JSON.stringify({ code: status, error_code: code, msg }), {
    status,
    headers: { "content-type": "application/json", ...cors },
  });
}

/** The address Auth hands the SMS hook: the first in X-Forwarded-For. */
const callerAddress = (req: Request) =>
  req.headers.get("x-forwarded-for")?.split(",")[0].trim() || null;

/** `digits` were asked about without an account being wanted, and Auth has answered. */
async function countIfNoAccount(
  response: Response,
  digits: unknown,
  req: Request,
  deps: OtpDeps,
): Promise<void> {
  const answer = await response.json().catch(() => null);
  if (response.status !== 422 || (answer?.error_code ?? answer?.code) !== "otp_disabled") return;
  const phone = `+${digits}`;
  if (INDIAN_MOBILE.test(phone)) await deps.countSilent(phone, callerAddress(req));
}

const unreadable = () => authError(400, "validation_failed", "That request couldn't be read.");

/** The same for every request that must not say who has an account. */
const accepted = () =>
  new Response("{}", { status: 200, headers: { "content-type": "application/json", ...cors } });

const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);

/** The request's JSON, or null when it is unreadable or too long. */
async function readSmall(req: Request): Promise<unknown> {
  const decoder = new TextDecoder();
  let text = "";
  let size = 0;
  for await (const chunk of req.body ?? []) {
    size += chunk.length;
    if (size > MAX_BODY_BYTES) return null;
    text += decoder.decode(chunk, { stream: true });
  }
  try {
    return JSON.parse(text);
  } catch {
    return null;
  }
}

/**
 * The body Auth is sent, made from these fields and nothing else. Whatever else a
 * caller sends is dropped, `data` above all. Auth uses some of it only when it has
 * to make the account, and nothing the caller can see may depend on that; so a
 * link's code challenge goes with an email only.
 */
function rebuild(raw: Record<string, unknown>): Record<string, unknown> | null {
  const body: Record<string, unknown> = {};
  for (const field of TEXT) {
    const value = raw[field];
    if (value === undefined || value === null || value === "") continue;
    if (typeof value !== "string" || value.length > 2000) return null;
    body[field] = value;
  }
  if (body.phone) {
    delete body.code_challenge;
    delete body.code_challenge_method;
  }
  const security = raw.gotrue_meta_security;
  if (isObject(security) && typeof security.captcha_token === "string") {
    body.gotrue_meta_security = { captcha_token: security.captcha_token };
  }
  const create = raw.create_user;
  if (create !== undefined && create !== null) {
    if (typeof create !== "boolean") return null;
    body.create_user = create;
  }
  // Exactly one of the two.
  return !body.phone === !body.email ? null : body;
}

export async function handleOtp(req: Request, deps: OtpDeps): Promise<Response> {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (req.method !== "POST") return new Response(null, { status: 405, headers: cors });
  const soonest = deps.wait(ANSWER_MS);
  const response = await requestCode(req, deps);
  await soonest;
  return response;
}

async function requestCode(req: Request, deps: OtpDeps): Promise<Response> {
  try {
    const raw = await readSmall(req);
    const body = isObject(raw) ? rebuild(raw) : null;
    if (!body) return unreadable();

    // By email, only staff and partners sign in, and not from outside.
    let quiet = true;
    if (typeof body.phone === "string") {
      // Auth reads +91 98..., 9198... and 91 98... as one number.
      const digits = body.phone.replace(/[\s+]/g, "");
      if (!/^\d{8,15}$/.test(digits)) return unreadable();
      body.phone = digits;
      const key = `otp:${await deps.hash(digits)}`;
      if (body.create_user === false) await mark(key, deps);
      // Never refused here: whoever asks about a number can't keep its codes away.
      else quiet = await marked(key, deps);
    }

    const url = new URL(deps.authUrl);
    // Only a link sent by email goes anywhere.
    const redirectTo = body.email ? new URL(req.url).searchParams.get("redirect_to") : null;
    if (redirectTo) url.searchParams.set("redirect_to", redirectTo);
    const headers = new Headers({ "content-type": "application/json" });
    for (const name of HEADERS) {
      const value = req.headers.get(name);
      if (value !== null) headers.set(name, value);
    }
    const asked = deps.fetch(url.href, {
      method: "POST",
      headers,
      body: JSON.stringify(body),
      redirect: "manual",
      signal: AbortSignal.timeout(10_000),
    });

    if (quiet) {
      deps.later(
        asked.then((response) => countIfNoAccount(response, body.phone, req, deps)).catch(
          (error) => console.error("otp_send", error instanceof Error ? error.name : "unknown"),
        ),
      );
      return accepted();
    }
    const response = await asked;
    const reply = new Headers(cors);
    for (
      const name of ["content-type", "x-supabase-api-version", "x-sb-error-code", "retry-after"]
    ) {
      const value = response.headers.get(name);
      if (value !== null) reply.set(name, value);
    }
    return new Response(response.body, { status: response.status, headers: reply });
  } catch (error) {
    console.error("otp_unavailable", error instanceof Error ? error.message : "unknown");
    reportError(error, "auth-otp");
    return authError(503, "unexpected_failure", "Sign-in is unavailable. Try again shortly.");
  }
}
