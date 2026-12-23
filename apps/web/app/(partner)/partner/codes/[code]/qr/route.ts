import { requirePartner } from "@/lib/auth";
import { normalizeCode } from "@/lib/codes";
import { getCodes } from "@/lib/partner/data";
import { qrModules, qrPng } from "@/lib/partner/qr";

// One of the host's own links as a QR picture to print or send on.
export async function GET(_: Request, context: RouteContext<"/partner/codes/[code]/qr">) {
  await requirePartner();
  const wanted = normalizeCode((await context.params).code);
  const code = (await getCodes()).find((c) => c.code === wanted);
  // The address comes from the database, never from the request.
  if (!code?.url) return new Response("Not found", { status: 404 });
  return new Response(new Uint8Array(qrPng(qrModules(code.url))), {
    headers: {
      "Content-Type": "image/png",
      "Content-Disposition": `attachment; filename="mila-${code.code}.png"`,
      "Cache-Control": "private, no-store",
    },
  });
}
