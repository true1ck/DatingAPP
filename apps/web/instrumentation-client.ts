import { sendClientError } from "./lib/client-report.ts";

// What nothing caught in the browser; error pages report what they caught.
window.addEventListener("error", (event) => sendClientError(event.error));
window.addEventListener("unhandledrejection", (event) => sendClientError(event.reason));
