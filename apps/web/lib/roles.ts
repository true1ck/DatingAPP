// Which staff role opens which admin page. The database checks again on every
// call; this decides the menu and turns people away with a clear answer.

export type StaffRole = "owner" | "reviewer" | "safety" | "support" | "analyst";

const anyRole: readonly StaffRole[] = ["owner", "reviewer", "safety", "support", "analyst"];
const reviewers: readonly StaffRole[] = ["owner", "reviewer"];

const safety: readonly StaffRole[] = ["owner", "safety"];
const lookup: readonly StaffRole[] = ["owner", "support", "safety"];
const money: readonly StaffRole[] = ["owner", "support"];
// Safety staff answer what is about safety; the database shows them only that.
const inbox: readonly StaffRole[] = ["owner", "support", "safety"];
const privacy: readonly StaffRole[] = ["owner", "support"];
const events: readonly StaffRole[] = ["owner", "reviewer", "safety"];

// Safety first: it is the one that can't wait.
export const adminSections = [
  { href: "/admin", label: "Overview", roles: anyRole },
  { href: "/admin/safety", label: "Safety", roles: safety },
  { href: "/admin/verification", label: "Identity checks", roles: safety },
  { href: "/admin/support", label: "Support", roles: inbox },
  { href: "/admin/members", label: "Members", roles: lookup },
  { href: "/admin/waitlist", label: "Waiting list", roles: privacy },
  { href: "/admin/payments", label: "Payments", roles: money },
  { href: "/admin/matches", label: "Match review", roles: reviewers },
  { href: "/admin/review", label: "Profile review", roles: reviewers },
  { href: "/admin/edits", label: "Edits and flags", roles: reviewers },
  { href: "/admin/events", label: "Events", roles: events },
  { href: "/admin/venues", label: "Venues", roles: ["owner"] },
  { href: "/admin/partners", label: "Partners", roles: ["owner"] },
  { href: "/admin/numbers", label: "Numbers", roles: anyRole },
  { href: "/admin/fairness", label: "Fairness", roles: anyRole },
  { href: "/admin/feedback", label: "Date feedback", roles: safety },
  { href: "/admin/service", label: "Service levels", roles: anyRole },
  { href: "/admin/data-requests", label: "Data requests", roles: privacy },
  { href: "/admin/breach", label: "Breach notice", roles: ["owner"] },
  { href: "/admin/config", label: "Settings", roles: ["owner"] },
  { href: "/admin/staff", label: "Staff", roles: ["owner"] },
  // Each of them for their own account.
  { href: "/admin/mfa", label: "Two-step sign-in", roles: anyRole },
] as const;

export function hasRole(roles: readonly StaffRole[], allowed: readonly StaffRole[]): boolean {
  return roles.some((role) => allowed.includes(role));
}

/** Where someone signed in goes instead of a staff page; null lets them in. */
export function staffDetour(
  viewer: { roles: readonly StaffRole[]; sessionExpired: boolean; needsSecondFactor: boolean },
  allowed?: readonly StaffRole[],
): string | null {
  if (viewer.roles.length === 0) return "/no-access";
  // Ahead of the second step: a new code doesn't renew an old session.
  if (viewer.sessionExpired) return "/login?status=expired";
  if (viewer.needsSecondFactor) return "/admin/mfa";
  if (allowed && !hasRole(viewer.roles, allowed)) return "/admin?denied=1";
  return null;
}

/** The role lists pages pass to `requireStaff`. */
export const reviewerRoles = reviewers;
export const ownerOnly: readonly StaffRole[] = ["owner"];
/** Who may look any member up (`admin_member_search`, `admin_member`). */
export const memberLookupRoles = lookup;
/** Reports, incidents, suspensions, bans and date cancellations. */
export const safetyRoles = safety;
/** Refunds (`admin_refund`). */
export const moneyRoles = money;
/** The support inbox. Safety staff see and answer what is about safety. */
export const supportRoles = inbox;
/** Copies and deletions of people's data, and the waiting list. */
export const privacyRoles = privacy;
/** Approved events that can still be cancelled (`admin_events`). */
export const eventRoles = events;

export function adminMenu(roles: readonly StaffRole[]) {
  return adminSections.filter((section) => hasRole(roles, section.roles));
}

/** What `/no-access` says to someone signed in who opened the wrong half. */
export function noAccess(viewer: { roles: readonly StaffRole[]; partner: boolean }): {
  say: string;
  home: { href: string; label: string } | null;
} {
  if (viewer.partner && viewer.roles.length === 0) {
    return {
      say: "This part is for Mila staff.",
      home: { href: "/partner", label: "Go to your partner pages" },
    };
  }
  if (viewer.roles.length > 0 && !viewer.partner) {
    return {
      say: "This part is for partners.",
      home: { href: "/admin", label: "Go to the admin tool" },
    };
  }
  return {
    say: "This account isn't set up for the partner dashboard or the admin tool, or has been switched off.",
    home: null,
  };
}
