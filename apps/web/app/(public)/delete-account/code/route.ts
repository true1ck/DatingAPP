import { visitorHeaders } from "@/lib/client-ip";
import { indianMobile, requestCode } from "@/lib/delete-account";
import { onMilaHost, supabaseEnv } from "@/lib/env";

/**
 * Sends the sign-in code for /delete-account. The browser asks here, never Auth
 * itself, whose answers differ between a number with an account and one without.
 */
export async function POST(request: Request) {
  // A JSON body, which another site's page can't send without asking first.
  const json = request.headers.get("content-type")?.startsWith("application/json");
  const body = json ? await request.json().catch(() => null) : null;
  const phone = indianMobile(String(body?.phone ?? ""));
  if (!phone) return new Response(null, { status: 400 });

  const { url, key } = supabaseEnv();
  const visitor = visitorHeaders(request.headers, onMilaHost());
  const address = visitor["x-mila-client-ip"];
  const asked = await requestCode(phone, {
    url,
    key,
    headers: address ? { ...visitor, "x-forwarded-for": address } : visitor,
  });
  return new Response(null, { status: asked ? 200 : 503 });
}
