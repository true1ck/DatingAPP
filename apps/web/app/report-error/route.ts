import { siteUrl } from "@/lib/env";
import { browser, maskPath, sendReport } from "@/lib/report";

export const dynamic = "force-dynamic";

const done = () => new Response(null, { status: 204 });

/**
 * Errors our own pages met in a browser (instrumentation-client.ts). Anyone can
 * post, so it takes little, a few a minute, from this site only, and sends it on
 * scrubbed; nothing about who posted goes with it.
 */
export async function POST(request: Request) {
  if (!process.env.SENTRY_DSN) return done();
  if (request.headers.get("origin") !== new URL(siteUrl()).origin) return done();
  const raw = await request.text();
  if (raw.length > 8192) return done();
  let body: Record<string, unknown>;
  try {
    body = JSON.parse(raw) as Record<string, unknown>;
  } catch {
    return done();
  }
  const text = (key: string) => (typeof body?.[key] === "string" ? (body[key] as string) : "");
  if (!text("type")) return done();
  await sendReport(
    { type: text("type"), message: text("message"), stack: text("stack") },
    { service: "web-browser", function: maskPath(text("path")) },
    { allow: browser },
  );
  return done();
}
