import { createClient } from "@supabase/supabase-js";
import type { Database } from "@mila/db-types";
import { supabaseEnv } from "@/lib/env";

/** For public pages: nobody is signed in and no cookie is read. */
export function createAnonymousClient(headers: Record<string, string> = {}) {
  const { url, key } = supabaseEnv();
  return createClient<Database>(url, key, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
    global: {
      headers,
      // A public page must not hang because the database does.
      fetch: (input, init) => fetch(input, { ...init, signal: AbortSignal.timeout(5000) }),
    },
  });
}
