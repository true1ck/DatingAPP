import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { privatePictureHeaders as headers } from "@/lib/private-picture";
import { safetyRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

// The new selfie of a member being checked again, read with the staff member's
// own token and passed through, as the first selfie is.
export async function GET(
  _: Request,
  { params }: RouteContext<"/admin/verification/again/[id]/selfie">,
) {
  await requireStaff(safetyRoles);
  const { id } = await params;
  const none = () => new Response(null, { status: 404, headers });
  if (!isUuid(id)) return none();
  const supabase = await createClient();
  const found = await supabase.rpc("admin_selfie_check_path", { check_id: id });
  if (found.error || !found.data) return none();
  const { data, error } = await supabase.storage
    .from("selfies")
    .download(found.data, {}, { cache: "no-store" });
  if (error) return none();
  return new Response(data, { headers: { ...headers, "Content-Type": "image/jpeg" } });
}
