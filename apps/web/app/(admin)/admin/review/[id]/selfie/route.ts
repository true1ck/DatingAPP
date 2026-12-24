import { isUuid } from "@/lib/codes";
import { requireStaff } from "@/lib/auth";
import { privatePictureHeaders as headers } from "@/lib/private-picture";
import { reviewerRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

// The selfie of the person whose profile is being reviewed, to compare with
// their photos. The database says which file, only while the profile waits,
// and records the look. Passed through here: there is no address to copy.
export async function GET(_: Request, { params }: RouteContext<"/admin/review/[id]/selfie">) {
  await requireStaff(reviewerRoles);
  const { id } = await params;
  const none = () => new Response(null, { status: 404, headers });
  if (!isUuid(id)) return none();
  const supabase = await createClient();
  const found = await supabase.rpc("admin_review_selfie", { user_id: id });
  if (found.error || !found.data) return none();
  const { data, error } = await supabase.storage
    .from("selfies")
    .download(found.data, {}, { cache: "no-store" });
  if (error) return none();
  return new Response(data, { headers: { ...headers, "Content-Type": "image/jpeg" } });
}
