// One response shape for every function (plan section 10).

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

export function errorResponse(error: unknown): Response {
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
  return json({
    error: {
      code: "server",
      message: "Something went wrong. Try again.",
      fields: null,
      retryable: true,
    },
  }, 500);
}
