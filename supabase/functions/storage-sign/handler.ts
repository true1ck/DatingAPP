// Signing a link to a private file, from outside. The proxy sends
// POST /storage/v1/object/sign/... here (deploy/). No link it makes lasts more
// than an hour. Who may sign what is still Storage's decision, on the caller's
// own token.
import { corsHeaders } from "../_shared/http.ts";
import { reportError } from "../_shared/report.ts";

export interface SignDeps {
  /** Storage's signing endpoint, reached directly and not through the proxy. */
  signUrl: string;
  fetch: typeof fetch;
}

export const MAX_SECONDS = 3600;
const MAX_PATHS = 500;
const TRANSFORM = ["width", "height", "resize", "quality", "format"] as const;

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
};

// Storage's own error shape, so the client libraries read it like any other.
function refuse(status: number, error: string, message: string): Response {
  return new Response(JSON.stringify({ statusCode: String(status), error, message }), {
    status,
    headers: { "content-type": "application/json", ...cors },
  });
}

const unreadable = () => refuse(400, "InvalidRequest", "That request couldn't be read.");

const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);

/** "photos" or "photos/<folder>/<file>", from whatever follows the function's name. */
function target(pathname: string): string | null {
  const parts = pathname.replace(/^(\/functions\/v1)?\/storage-sign\/?/, "").split("/");
  if (parts.at(-1) === "") parts.pop();
  const plain = (part: string) => /^[A-Za-z0-9._-]+$/.test(part) && !/^\.+$/.test(part);
  return parts.length > 0 && parts.every(plain) ? parts.join("/") : null;
}

/** The body Storage is sent, made from these fields and nothing else. */
function rebuild(raw: Record<string, unknown>): Record<string, unknown> | string {
  const { expiresIn, paths, transform } = raw;
  // A number: Storage would also read a number written as text.
  if (!Number.isInteger(expiresIn) || (expiresIn as number) < 1) {
    return "expiresIn must be a whole number of seconds";
  }
  if ((expiresIn as number) > MAX_SECONDS) {
    return `expiresIn can't be more than ${MAX_SECONDS} seconds`;
  }
  const body: Record<string, unknown> = { expiresIn };
  if (paths !== undefined) {
    if (
      !Array.isArray(paths) || paths.length > MAX_PATHS ||
      !paths.every((path) => typeof path === "string" && path.length <= 1024)
    ) return "That request couldn't be read.";
    body.paths = paths;
  }
  if (transform !== undefined && transform !== null) {
    if (!isObject(transform)) return "That request couldn't be read.";
    body.transform = Object.fromEntries(
      TRANSFORM.map((key) => [key, transform[key]])
        .filter(([, value]) => typeof value === "string" || typeof value === "number"),
    );
  }
  return body;
}

export async function handleSign(req: Request, deps: SignDeps): Promise<Response> {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (req.method !== "POST") return new Response(null, { status: 405, headers: cors });
  try {
    const path = target(new URL(req.url).pathname);
    const raw = await req.json().catch(() => null);
    if (path === null || !isObject(raw)) return unreadable();
    const body = rebuild(raw);
    if (typeof body === "string") return refuse(400, "InvalidRequest", body);

    const headers = new Headers({ "content-type": "application/json" });
    for (const name of HEADERS) {
      const value = req.headers.get(name);
      if (value !== null) headers.set(name, value);
    }
    const response = await deps.fetch(`${deps.signUrl}/${path}`, {
      method: "POST",
      headers,
      body: JSON.stringify(body),
      redirect: "manual",
      signal: AbortSignal.timeout(10_000),
    });
    const reply = new Headers(cors);
    const type = response.headers.get("content-type");
    if (type !== null) reply.set("content-type", type);
    return new Response(response.body, { status: response.status, headers: reply });
  } catch (error) {
    console.error("sign_unavailable", error instanceof Error ? error.message : "unknown");
    reportError(error, "storage-sign");
    return refuse(503, "Unavailable", "Try again shortly.");
  }
}
