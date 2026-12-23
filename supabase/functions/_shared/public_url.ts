// The address a member reaches the API on. Inside the network, functions talk to
// an internal host, so links handed to people have to be rebuilt.
import type { SupabaseClient } from "@supabase/supabase-js";

const HOST = /^[A-Za-z0-9.-]+(:[0-9]{1,5})?$/;
const PRIVATE =
  /^(localhost|127\.[0-9.]+|10\.[0-9.]+|192\.168\.[0-9.]+|172\.(1[6-9]|2[0-9]|3[01])\.[0-9.]+)$/;

/**
 * The same rule as public.public_file_url: `app_config.api_url` when set,
 * otherwise the address the request came in on. Anything public is https.
 */
export function publicBase(headers: Headers, configured?: string | null): string | null {
  if (configured) return configured.replace(/\/+$/, "");
  let host = headers.get("x-forwarded-host") ?? headers.get("host") ?? "";
  if (!HOST.test(host)) return null;
  const name = host.split(":")[0];
  if (!PRIVATE.test(name)) return `https://${name}`;
  const proto = headers.get("x-forwarded-proto") === "https" ? "https" : "http";
  const port = headers.get("x-forwarded-port") ?? "";
  if (!host.includes(":") && /^[0-9]{1,5}$/.test(port) && port !== "80" && port !== "443") {
    host = `${host}:${port}`;
  }
  return `${proto}://${host}`;
}

/** A link Storage made, moved to the public address. */
export function rebase(url: string, base: string): string {
  const link = new URL(url);
  return `${base}${link.pathname}${link.search}`;
}

export async function configuredApiUrl(db: SupabaseClient): Promise<string | null> {
  const { data, error } = await db.from("app_config").select("value")
    .eq("key", "api_url").maybeSingle();
  if (error) throw new Error(`database: ${error.message}`);
  return typeof data?.value === "string" && data.value ? data.value : null;
}
