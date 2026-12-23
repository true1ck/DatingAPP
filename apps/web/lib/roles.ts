// Which staff role opens which admin page. The database checks again on every
// call; this decides the menu and turns people away with a clear answer.

export type StaffRole = "owner" | "reviewer" | "safety" | "support" | "analyst";

const anyRole: readonly StaffRole[] = ["owner", "reviewer", "safety", "support", "analyst"];
const reviewers: readonly StaffRole[] = ["owner", "reviewer"];

export const adminSections = [
  { href: "/admin", label: "Overview", roles: anyRole },
  { href: "/admin/matches", label: "Match review", roles: reviewers },
  { href: "/admin/review", label: "Profile review", roles: reviewers },
  { href: "/admin/edits", label: "Edits and flags", roles: reviewers },
  { href: "/admin/venues", label: "Venues", roles: ["owner"] },
] as const;

export function hasRole(roles: readonly StaffRole[], allowed: readonly StaffRole[]): boolean {
  return roles.some((role) => allowed.includes(role));
}

/** The role lists pages pass to `requireStaff`. */
export const reviewerRoles = reviewers;
export const ownerOnly: readonly StaffRole[] = ["owner"];

export function adminMenu(roles: readonly StaffRole[]) {
  return adminSections.filter((section) => hasRole(roles, section.roles));
}
