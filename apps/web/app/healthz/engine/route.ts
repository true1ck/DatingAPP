export const dynamic = "force-dynamic";

/**
 * The matching engine's health, for an outside uptime monitor: the engine itself
 * is not reachable from outside. 404 where no engine address is set.
 */
export async function GET() {
  const url = process.env.ENGINE_HEALTH_URL;
  if (!url) return new Response(null, { status: 404 });
  let ok = false;
  try {
    const response = await fetch(url, { cache: "no-store", signal: AbortSignal.timeout(3000) });
    ok = response.ok;
    await response.body?.cancel();
  } catch {
    console.error("engine health check failed");
  }
  return Response.json(
    { ok },
    { status: ok ? 200 : 503, headers: { "Cache-Control": "no-store" } },
  );
}
