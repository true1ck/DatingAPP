import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { privatePictureHeaders as headers } from "@/lib/private-picture";
import { safetyRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

// The picture kept of a banned member's face. The database says which file and
// records the look; it is passed through here, so there is no address to copy.
export async function GET(_: Request, { params }: RouteContext<"/admin/faces/[id]">) {
  await requireStaff(safetyRoles);
  const { id } = await params;
  const none = () => new Response(null, { status: 404, headers });
  if (!isUuid(id)) return none();
  const supabase = await createClient();
  const found = await supabase.rpc("admin_banned_face_path", { face_id: id });
  if (found.error || !found.data) return none();
  const { data, error } = await supabase.storage
    .from("banned-faces")
    .download(found.data, {}, { cache: "no-store" });
  if (error) return none();
  return new Response(data, { headers: { ...headers, "Content-Type": "image/jpeg" } });
}
