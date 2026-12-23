import { assetLinks } from "@/lib/well-known";

export const dynamic = "force-dynamic";

export function GET() {
  const body = assetLinks(process.env);
  return body ? Response.json(body) : new Response("Not found", { status: 404 });
}
