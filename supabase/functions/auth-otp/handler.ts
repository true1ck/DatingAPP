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
import { INDIAN_MOBILE } from "../_shared/code_requests.ts";
import { corsHeaders } from "../_shared/http.ts";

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
}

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
const TEXT = ["email", "phone", "channel", "code_challenge", "code_challenge_method"] as const;
const OBJECTS = ["data", "gotrue_meta_security"] as const;

const HEADERS = [
  "apikey",
  "authorization",
  "content-type",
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

/** The body Auth is sent, made from the fields above and nothing else. */
function rebuild(raw: Record<string, unknown>): Record<string, unknown> | null {
  const body: Record<string, unknown> = {};
  for (const field of TEXT) {
    const value = raw[field];
    if (value === undefined || value === null || value === "") continue;
    if (typeof value !== "string" || value.length > 2000) return null;
    body[field] = value;
  }
  for (const field of OBJECTS) {
    const value = raw[field];
    if (value === undefined || value === null) continue;
    if (!isObject(value)) return null;
    body[field] = value;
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
  try {
    const raw = await req.json().catch(() => null);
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
    const redirectTo = new URL(req.url).searchParams.get("redirect_to");
    if (redirectTo) url.searchParams.set("redirect_to", redirectTo);
    const headers = new Headers();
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
    return authError(503, "unexpected_failure", "Sign-in is unavailable. Try again shortly.");
  }
}
