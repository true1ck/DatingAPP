// Settings are read where they are used, so `next build` works without a
// configured project.

/**
 * `url` is where this server reaches the API, `publicUrl` where browsers do.
 * They differ inside the deployment's container network.
 */
export function supabaseEnv() {
  const publicUrl = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
  if (!publicUrl || !key) {
    throw new Error("Set the NEXT_PUBLIC_SUPABASE_* variables (see .env.example).");
  }
  return { url: process.env.SUPABASE_INTERNAL_URL || publicUrl, publicUrl, key };
}

/**
 * Whether this server is part of a `mila` install: deploy/compose.yml is the one
 * place SUPABASE_INTERNAL_URL is set. There the proxy in front is the only way
 * in, and some settings are the host's to make. Never set it on a server that
 * browsers can reach directly.
 */
export function onMilaHost() {
  return Boolean(process.env.SUPABASE_INTERNAL_URL);
}

export function siteUrl() {
  const url = process.env.SITE_URL;
  if (url) return url.replace(/\/$/, "");
  if (process.env.NODE_ENV !== "production") return "http://localhost:3000";
  throw new Error("Set SITE_URL.");
}

/**
 * The session cookie. Named explicitly, because the library's default comes from
 * the API address, which is not the same inside and outside the deployment. Only
 * the server reads it, so scripts can't.
 */
export function sessionCookieOptions() {
  return {
    name: "mila-auth",
    path: "/",
    sameSite: "lax" as const,
    httpOnly: true,
    secure: siteUrl().startsWith("https://"),
  };
}
