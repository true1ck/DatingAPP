/** Read where used, so `next build` works without a configured project. */
export function supabaseEnv() {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
  if (!url || !key) throw new Error("Set the NEXT_PUBLIC_SUPABASE_* variables (see .env.example).");
  return { url, key };
}

export function siteUrl() {
  const url = process.env.SITE_URL;
  if (url) return url.replace(/\/$/, "");
  if (process.env.NODE_ENV !== "production") return "http://localhost:3000";
  throw new Error("Set SITE_URL.");
}
