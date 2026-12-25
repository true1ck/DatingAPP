// The lock on guessed sign-in codes. A proxy sends /auth/v1/verify here (GET
// and POST); this counts the try, then passes a rebuilt request to Auth.
//
// Auth also accepts a hash of the number and its code ("token_hash"), which
// names nobody and so could be guessed without any lock. A hash is passed on
// only when it belongs to an account that signs in by email (staff, partners).
import { corsHeaders } from "../_shared/http.ts";
import { reportError } from "../_shared/report.ts";

export interface VerifyDeps {
  /** Auth's verify endpoint, reached directly and not through the proxy. */
  authUrl: string;
  /** Counts a try and says whether it may go ahead. */
  attempt(key: string, limit: number, windowSeconds: number): Promise<boolean>;
  settle(key: string, outcome: "success" | "unknown"): Promise<void>;
  emailLinkAllowed(tokenHash: string): Promise<boolean>;
  /** Whether `code` is the one Auth sent to this number (digits only). */
  codeMatches(phone: string, code: string): Promise<boolean>;
  /** Keeps numbers, addresses and IPs out of the database. */
  hash(value: string): Promise<string>;
  fetch: typeof fetch;
}

export const WINDOW_SECONDS = 900;
const PER_ACCOUNT = 5;
const LINKS_PER_IP = 10;
const LINKS_IN_ALL = 100;

/** Only these reach Auth, under exactly these names. */
const FIELDS = [
  "type",
  "token",
  "phone",
  "email",
  "token_hash",
  "redirect_to",
  "code_challenge",
  "code_challenge_method",
] as const;

// Not x-supabase-api-version: with it Auth words a refusal another way, and
// hideBan has to read every one.
const HEADERS = [
  "apikey",
  "authorization",
  "content-type",
  "x-client-info",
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
function authError(status: number, code: string, msg: string, extra = {}): Response {
  return new Response(JSON.stringify({ code: status, error_code: code, msg }), {
    status,
    headers: { "content-type": "application/json", ...cors, ...extra },
  });
}

const unreadable = () => authError(400, "validation_failed", "That request couldn't be read.");

/**
 * Auth refuses a banned account before it looks at the code. Only someone who
 * has the code it sent may learn that; anyone else is told what a wrong code is
 * told, as for a number with no account.
 */
async function hideBan(
  response: Response,
  phone: string,
  code: string,
  deps: VerifyDeps,
): Promise<Response> {
  const text = await response.text();
  const again = () => new Response(text, { status: response.status, headers: response.headers });
  let errorCode: unknown;
  try {
    errorCode = JSON.parse(text)?.error_code;
  } catch {
    return again();
  }
  if (errorCode !== "user_banned" || await deps.codeMatches(phone, code)) return again();
  return authError(403, "otp_expired", "Token has expired or is invalid");
}

interface Lock {
  key: string;
  limit: number;
  /** A right code clears the count only for the account it names. */
  clears: boolean;
}

function clientIp(req: Request): string {
  return req.headers.get("x-mila-client-ip")?.trim() ||
    req.headers.get("x-forwarded-for")?.split(",").at(-1)?.trim() || "unknown";
}

async function linkLocks(req: Request, deps: VerifyDeps): Promise<Lock[]> {
  return [
    { key: `ip:${await deps.hash(clientIp(req))}`, limit: LINKS_PER_IP, clears: false },
    { key: "links", limit: LINKS_IN_ALL, clears: false },
  ];
}

/** What to count this request against, and what to send on; or a refusal. */
async function prepare(
  req: Request,
  deps: VerifyDeps,
): Promise<
  | {
    locks: Lock[];
    hash?: string;
    url: string;
    body?: string;
    sms?: { phone: string; code: string };
  }
  | Response
> {
  const incoming = new URL(req.url);
  const url = new URL(deps.authUrl);
  const redirectTo = incoming.searchParams.get("redirect_to");
  if (redirectTo) url.searchParams.set("redirect_to", redirectTo);

  if (req.method === "GET") {
    // A link clicked in an email: its "token" is a hash.
    const token = incoming.searchParams.get("token") ?? "";
    const type = incoming.searchParams.get("type") ?? "";
    if (!token || !type) return unreadable();
    url.searchParams.set("token", token);
    url.searchParams.set("type", type);
    return { locks: await linkLocks(req, deps), hash: token, url: url.href };
  }

  const raw = await req.json().catch(() => null);
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return unreadable();
  const body: Record<string, unknown> = {};
  for (const field of FIELDS) {
    const value = (raw as Record<string, unknown>)[field];
    if (value === undefined || value === null || value === "") continue;
    if (typeof value !== "string" || value.length > 2000) return unreadable();
    body[field] = value;
  }
  const security = (raw as Record<string, unknown>).gotrue_meta_security;
  if (security && typeof security === "object") body.gotrue_meta_security = security;

  const { token_hash: tokenHash, token, phone, email } = body as Record<string, string>;
  let locks: Lock[];
  let sms: { phone: string; code: string } | undefined;
  if (tokenHash) {
    if (token || phone || email) return unreadable();
    locks = await linkLocks(req, deps);
  } else if (phone && !email) {
    // Auth reads +91 98..., 9198... and 91 98... as one number.
    const digits = phone.replace(/[\s+]/g, "");
    if (!/^\d{8,15}$/.test(digits)) return unreadable();
    body.phone = digits;
    sms = { phone: digits, code: token ?? "" };
    locks = [{ key: `phone:${await deps.hash(digits)}`, limit: PER_ACCOUNT, clears: true }];
  } else if (email && !phone) {
    const address = email.trim().toLowerCase();
    body.email = address;
    locks = [{ key: `email:${await deps.hash(address)}`, limit: PER_ACCOUNT, clears: true }];
  } else {
    return unreadable();
  }
  return { locks, hash: tokenHash, url: url.href, body: JSON.stringify(body), sms };
}

/** Whether Auth accepted the code, refused it, or never judged it. */
function outcome(response: Response): "success" | "refused" | "unknown" {
  if (response.status >= 500 || response.status === 429) return "unknown";
  if (response.status >= 300 && response.status < 400) {
    const location = response.headers.get("location") ?? "";
    return /[#?&](access_token|code)=/.test(location) ? "success" : "refused";
  }
  return response.ok ? "success" : "refused";
}

export async function handleVerify(req: Request, deps: VerifyDeps): Promise<Response> {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (req.method !== "POST" && req.method !== "GET") {
    return new Response(null, { status: 405, headers: cors });
  }
  try {
    const request = await prepare(req, deps);
    if (request instanceof Response) return request;

    for (const lock of request.locks) {
      if (!(await deps.attempt(lock.key, lock.limit, WINDOW_SECONDS))) {
        return authError(
          429,
          "over_request_rate_limit",
          "Too many wrong codes. Try again in 15 minutes.",
          { "retry-after": String(WINDOW_SECONDS) },
        );
      }
    }
    if (request.hash !== undefined && !(await deps.emailLinkAllowed(request.hash))) {
      return authError(403, "otp_expired", "Email link is invalid or has expired");
    }

    const headers = new Headers();
    for (const name of HEADERS) {
      const value = req.headers.get(name);
      if (value !== null) headers.set(name, value);
    }
    let response: Response;
    try {
      response = await deps.fetch(request.url, {
        method: req.method,
        headers,
        body: request.body,
        redirect: "manual",
        signal: AbortSignal.timeout(10_000),
      });
    } catch (error) {
      for (const lock of request.locks) await deps.settle(lock.key, "unknown");
      throw error;
    }

    const result = outcome(response);
    if (result !== "refused") {
      for (const lock of request.locks) {
        await deps.settle(lock.key, result === "success" && lock.clears ? "success" : "unknown");
      }
    }
    if (request.sms && response.status === 403) {
      response = await hideBan(response, request.sms.phone, request.sms.code, deps);
    }
    const reply = new Headers(cors);
    for (const name of ["content-type", "location", "x-supabase-api-version", "retry-after"]) {
      const value = response.headers.get(name);
      if (value !== null) reply.set(name, value);
    }
    return new Response(response.body, { status: response.status, headers: reply });
  } catch (error) {
    // No count, no sign-in: an unreachable database must not lift the lock.
    console.error("verify_unavailable", error instanceof Error ? error.message : "unknown");
    reportError(error, "auth-verify");
    return authError(503, "unexpected_failure", "Sign-in is unavailable. Try again shortly.");
  }
}
