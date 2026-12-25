/** An error in the browser, told to our own server, which decides what goes on. */
let sent = 0;

export function sendClientError(error: unknown): void {
  // A few a page: the first says what there is to say.
  if (!(error instanceof Error) || sent >= 3) return;
  sent += 1;
  try {
    void fetch("/report-error", {
      method: "POST",
      keepalive: true,
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        type: error.name,
        message: error.message.slice(0, 1000),
        stack: (error.stack ?? "").slice(0, 4000),
        path: location.pathname,
      }),
    }).catch(() => {});
  } catch {
    // Reporting must never be what breaks.
  }
}
