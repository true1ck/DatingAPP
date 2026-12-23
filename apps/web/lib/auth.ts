import { redirect } from "next/navigation";
import { cache } from "react";
import { createClient } from "@/lib/supabase/server";

export type Viewer = { userId: string; isStaff: boolean; partnerId: string | null };

/** Who is signed in, and what they may open. Cached for one request. */
export const getViewer = cache(async (): Promise<Viewer | null> => {
  const supabase = await createClient();
  const { data } = await supabase.auth.getUser();
  if (!data.user) return null;

  const [staff, partner] = await Promise.all([
    supabase.rpc("is_staff"),
    supabase.rpc("current_partner_id"),
  ]);
  if (staff.error) throw new Error(`is_staff failed: ${staff.error.code}`);
  if (partner.error) throw new Error(`current_partner_id failed: ${partner.error.code}`);

  return {
    userId: data.user.id,
    isStaff: staff.data === true,
    partnerId: partner.data || null,
  };
});

export function homePath(viewer: Viewer) {
  if (viewer.isStaff) return "/admin";
  if (viewer.partnerId) return "/partner";
  return "/no-access";
}

export async function requireStaff() {
  const viewer = await getViewer();
  if (!viewer) redirect("/login");
  if (!viewer.isStaff) redirect("/no-access");
  return viewer;
}

export async function requirePartner() {
  const viewer = await getViewer();
  if (!viewer) redirect("/login");
  if (!viewer.partnerId) redirect("/no-access");
  return { ...viewer, partnerId: viewer.partnerId };
}
