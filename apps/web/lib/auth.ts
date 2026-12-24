import { redirect } from "next/navigation";
import { cache } from "react";
import { staffDetour, type StaffRole } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

export type Viewer = {
  userId: string;
  email: string | null;
  /** Staff roles that haven't been revoked. */
  roles: StaffRole[];
  /**
   * They have a role and a second factor is still owed: the database doesn't
   * count this session, or they set one up and haven't given it.
   */
  needsSecondFactor: boolean;
  /** Staff who signed in too long ago to count as staff: they sign in again. */
  sessionExpired: boolean;
  partner: { id: string; name: string } | null;
};

/** Who is signed in, and what they may open. Cached for one request. */
export const getViewer = cache(async (): Promise<Viewer | null> => {
  const supabase = await createClient();
  const { data } = await supabase.auth.getUser();
  if (!data.user) return null;
  const userId = data.user.id;

  const [staff, isStaff, partnerId, sessionCurrent] = await Promise.all([
    // Owners can read everyone's rows, so the filter matters.
    supabase.from("staff_roles").select("role").eq("user_id", userId).is("revoked_at", null),
    supabase.rpc("is_staff"),
    supabase.rpc("current_partner_id"),
    supabase.rpc("staff_session_current"),
  ]);
  if (staff.error) throw new Error(`staff_roles failed: ${staff.error.code}`);
  if (isStaff.error) throw new Error(`is_staff failed: ${isStaff.error.code}`);
  if (partnerId.error) throw new Error(`current_partner_id failed: ${partnerId.error.code}`);
  if (sessionCurrent.error) {
    throw new Error(`staff_session_current failed: ${sessionCurrent.error.code}`);
  }

  let partner: Viewer["partner"] = null;
  if (partnerId.data) {
    const row = await supabase.from("partners").select("name").eq("id", partnerId.data).single();
    if (row.error) throw new Error(`partners failed: ${row.error.code}`);
    partner = { id: partnerId.data, name: row.data.name };
  }

  const roles = staff.data.map((r) => r.role);
  // Where the server doesn't require a second step, someone who set one up is
  // still asked for it here.
  let missed = false;
  if (roles.length > 0 && data.user.factors?.some((f) => f.status === "verified")) {
    const claims = await supabase.auth.getClaims();
    missed = claims.data?.claims.aal !== "aal2";
  }
  return {
    userId,
    email: data.user.email ?? null,
    roles,
    needsSecondFactor: roles.length > 0 && (isStaff.data !== true || missed),
    sessionExpired: roles.length > 0 && sessionCurrent.data !== true,
    partner,
  };
});

export function homePath(viewer: Viewer) {
  const staff = viewer.roles.length > 0;
  if (staff && viewer.partner) return "/home";
  if (staff) return "/admin";
  if (viewer.partner) return "/partner";
  return "/no-access";
}

export async function requireViewer() {
  const viewer = await getViewer();
  if (!viewer) redirect("/login");
  return viewer;
}

/**
 * Staff only. With `allowed`, only those roles; others are sent to the overview
 * with a plain explanation. Every admin page and action calls this.
 */
export async function requireStaff(allowed?: readonly StaffRole[]) {
  const viewer = await getViewer();
  // Said plainly: they were on a staff page and are signed in no longer.
  if (!viewer) redirect("/login?status=signed_out");
  const detour = staffDetour(viewer, allowed);
  if (detour) redirect(detour);
  return viewer;
}

export async function requirePartner() {
  const viewer = await requireViewer();
  if (!viewer.partner) redirect("/no-access");
  return { ...viewer, partner: viewer.partner };
}
