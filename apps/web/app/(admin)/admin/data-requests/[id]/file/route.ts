import { isUuid } from "@/lib/codes";
import { requireStaff } from "@/lib/auth";
import { privacyRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

const headers = { "Cache-Control": "private, no-store", "X-Content-Type-Options": "nosniff" };

// A copy of someone's data for staff to send on, only where they can't sign in
// to fetch it. The database says which file and records the download.
export async function GET(_: Request, { params }: RouteContext<"/admin/data-requests/[id]/file">) {
  await requireStaff(privacyRoles);
  const { id } = await params;
  const none = () => new Response(null, { status: 404, headers });
  if (!isUuid(id)) return none();
  const supabase = await createClient();
  const found = await supabase.rpc("admin_export_file", { request_id: id });
  if (found.error || !found.data) return none();
  const { data, error } = await supabase.storage
    .from("exports")
    .download(found.data, {}, { cache: "no-store" });
  if (error) return none();
  // Copies made before they were pages are still JSON.
  const kind = String(found.data).endsWith(".json") ? "json" : "html";
  return new Response(data, {
    headers: {
      ...headers,
      "Content-Type": kind === "json" ? "application/json" : "text/html; charset=utf-8",
      // Always a download: what a member wrote is never shown on this origin.
      "Content-Disposition": `attachment; filename="mila-data-${id.slice(0, 8)}.${kind}"`,
    },
  });
}
