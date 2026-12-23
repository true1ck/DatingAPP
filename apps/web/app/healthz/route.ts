import { createAnonymousClient } from "@/lib/supabase/anonymous";

export const dynamic = "force-dynamic";

/** Up, and able to read from the database. */
export async function GET() {
  const { error } = await createAnonymousClient().from("cities").select("code").limit(1);
  if (error) console.error("health check failed", { code: error.code });
  return Response.json(
    { ok: !error },
    { status: error ? 503 : 200, headers: { "Cache-Control": "no-store" } },
  );
}
