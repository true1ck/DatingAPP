// For an uptime monitor: ok when the database answers through the API. It says
// nothing else, because anyone can call it.
import { createClient } from "@supabase/supabase-js";

const db = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  { auth: { persistSession: false } },
);

Deno.serve(async () => {
  let ok = false;
  try {
    const { error } = await db.from("cities").select("code").limit(1)
      .abortSignal(AbortSignal.timeout(3000));
    ok = !error;
  } catch {
    ok = false;
  }
  return Response.json({ ok }, {
    status: ok ? 200 : 503,
    headers: { "cache-control": "no-store" },
  });
});
