import { appleAssociation } from "@/lib/well-known";

export const dynamic = "force-dynamic";

export function GET() {
  const body = appleAssociation(process.env);
  // Response.json sets the JSON type, which Apple requires despite the name.
  return body ? Response.json(body) : new Response("Not found", { status: 404 });
}
