import { isUuid } from "@/lib/codes";
import { requireStaff } from "@/lib/auth";
import { privatePictureHeaders as headers } from "@/lib/private-picture";
import { safetyRoles } from "@/lib/roles";
import { getVerificationQueue } from "@/lib/rpc/verification";
import { createClient } from "@/lib/supabase/server";

// The selfie of someone waiting for a call, read with the staff member's own
// token, so the storage policy decides. It is passed through here and not
// linked, so there is no address to copy and nothing may keep it.
export async function GET(_: Request, { params }: RouteContext<"/admin/verification/[id]/selfie">) {
  await requireStaff(safetyRoles);
  const { id } = await params;
  const none = () => new Response(null, { status: 404, headers });
  if (!isUuid(id)) return none();
  // Only checks still waiting: a decided one's picture isn't shown again.
  const { checks } = await getVerificationQueue();
  const path = checks.find((c) => c.verification_id === id)?.selfie_path;
  if (!path) return none();
  const supabase = await createClient();
  const { data, error } = await supabase.storage
    .from("selfies")
    .download(path, {}, { cache: "no-store" });
  if (error) return none();
  return new Response(data, { headers: { ...headers, "Content-Type": "image/jpeg" } });
}
