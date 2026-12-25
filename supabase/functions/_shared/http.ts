// One response shape for every function (plan section 10).

import { reportError } from "./report.ts";

export function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", ...corsHeaders },
  });
}

export const corsHeaders: Record<string, string> = {
  "access-control-allow-origin": "*",
  "access-control-allow-headers":
    "authorization, x-client-info, apikey, content-type, idempotency-key",
  "access-control-allow-methods": "POST, GET, OPTIONS",
};

export class AppError extends Error {
  constructor(
    readonly code: string,
    message: string,
    readonly status = 400,
    readonly retryable = false,
  ) {
    super(message);
  }
}

export function errorResponse(error: unknown, where = "unknown"): Response {
  if (error instanceof AppError) {
    return json({
      error: {
        code: error.code,
        message: error.message,
        fields: null,
        retryable: error.retryable,
      },
    }, error.status);
  }
  // Never echo internals to the client. Log the type and message only: request
  // bodies can hold phone numbers and names.
  console.error(
    "unhandled",
    error instanceof Error ? `${error.name}: ${error.message}` : "unknown",
  );
  reportError(error, where);
  return json({
    error: {
      code: "server",
      message: "Something went wrong. Try again.",
      fields: null,
      retryable: true,
    },
  }, 500);
}

/** The function's own name, from the address it was reached at. */
export function functionName(req: Request): string {
  const parts = new URL(req.url).pathname.split("/").filter(Boolean);
  return parts.find((p) => p !== "functions" && p !== "v1") ?? "unknown";
}

/** CORS preflight, POST only, and the shared error shape around a handler. */
export function endpoint(handler: (req: Request) => Promise<Response>) {
  return async (req: Request): Promise<Response> => {
    if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: corsHeaders });
    if (req.method !== "POST") return new Response(null, { status: 405, headers: corsHeaders });
    try {
      return await handler(req);
    } catch (error) {
      return errorResponse(error, functionName(req));
    }
  };
}

export async function readJson(req: Request): Promise<Record<string, unknown>> {
  const body = await req.json().catch(() => null);
  if (body && typeof body === "object" && !Array.isArray(body)) return body;
  throw new AppError("invalid_request", "That request couldn't be read.");
}
