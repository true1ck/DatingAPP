import { createServerClient } from "@supabase/ssr";
import { cookies, headers } from "next/headers";
import type { Database } from "@mila/db-types";
import { visitorHeaders } from "@/lib/client-ip";
import { onMilaHost, sessionCookieOptions, supabaseEnv } from "@/lib/env";

/** A client that acts as the signed-in person, so row-level security applies. */
export async function createClient() {
  const store = await cookies();
  const { url, key } = supabaseEnv();
  return createServerClient<Database>(url, key, {
    cookieOptions: sessionCookieOptions(),
    global: { headers: visitorHeaders(await headers(), onMilaHost()) },
    cookies: {
      getAll: () => store.getAll(),
      setAll: (toSet) => {
        try {
          for (const { name, value, options } of toSet) store.set(name, value, options);
        } catch {
          // Server Components can't write cookies; proxy.ts refreshes the session.
        }
      },
    },
  });
}
