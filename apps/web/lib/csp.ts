type Options = {
  nonce: string;
  /** Origin of the API as browsers reach it: photos load from there. */
  apiOrigin: string;
  /** The site is served over HTTPS. */
  secure: boolean;
  /** `next dev` needs eval and injected styles. */
  dev: boolean;
};

/**
 * The policy for every page this app serves. The Flutter web app under /app/ is
 * served by the reverse proxy with its own.
 */
export function contentSecurityPolicy({ nonce, apiOrigin, secure, dev }: Options): string {
  const socket = apiOrigin.replace(/^http/, "ws");
  return [
    "default-src 'self'",
    `script-src 'self' 'nonce-${nonce}' 'strict-dynamic'${dev ? " 'unsafe-eval'" : ""}`,
    `style-src 'self' ${dev ? "'unsafe-inline'" : `'nonce-${nonce}'`}`,
    // data: is the authenticator QR code.
    `img-src 'self' data: ${apiOrigin}`,
    `connect-src 'self' ${apiOrigin}${dev ? ` ${socket} ws://localhost:* ws://127.0.0.1:*` : ""}`,
    "font-src 'self'",
    "object-src 'none'",
    "frame-src 'none'",
    "base-uri 'self'",
    "form-action 'self'",
    "frame-ancestors 'none'",
    // Over plain HTTP this would break a local API and its photos.
    ...(secure ? ["upgrade-insecure-requests"] : []),
  ].join("; ");
}
