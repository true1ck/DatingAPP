/** Shapes and words for the staff page (supabase/migrations/0023_sign_in_hardening.sql). */
import { errorText, type ErrorTable } from "../errors.ts";
import type { StaffRole } from "../roles.ts";

export type StaffMember = {
  user_id: string;
  email: string | null;
  roles: StaffRole[];
  /** A verified authenticator is set up. */
  mfa: boolean;
  granted_at: string;
  last_sign_in_at: string | null;
};

/** `admin_access_review`: the last quarterly look at who can get in. */
export type AccessReview = {
  last: { at: string; by: string | null; note: string | null } | null;
  due_at: string | null;
};

export const staffRoles: { role: StaffRole; label: string; can: string }[] = [
  { role: "owner", label: "Owner", can: "Everything, including staff and cafés." },
  {
    role: "safety",
    label: "Safety",
    can: "Reports and incidents, identity checks, members; suspend, ban and cancel dates.",
  },
  {
    role: "support",
    label: "Support",
    can: "Look members up, send them messages and refund payments.",
  },
  {
    role: "reviewer",
    label: "Reviewer",
    can: "Review profiles, photos, messages and the week's matches.",
  },
  { role: "analyst", label: "Analyst", can: "Read the overview and matching numbers." },
];

export function roleLabel(role: string): string {
  return staffRoles.find((r) => r.role === role)?.label ?? role;
}

const messages: ErrorTable = {
  invalid_email: "Enter a full email address.",
  invalid_request: "Choose a role.",
  already_member:
    "That address belongs to a member, or they already have that access. Use a work address.",
  site_url_missing:
    "The website's address hasn't been set, so no link can be made. Set it in Settings, then invite them again.",
  last_owner: "There must always be an owner. Add another owner first.",
  too_long: "Keep the note under 500 characters.",
  not_allowed: "Your role can't do this. Nobody can reset their own authenticator.",
  not_found: "They don't have that role any more.",
};

export function staffError(code: unknown): string | null {
  return errorText(messages, code);
}

const notices: Record<string, string> = {
  removed: "Role removed. It takes effect at once.",
  mfa_reset:
    "Authenticator removed and they are signed out. They set up a new one when they next sign in.",
  reviewed: "Access review recorded.",
};

export function staffNotice(code: unknown): string | null {
  return typeof code === "string" && Object.hasOwn(notices, code) ? notices[code]! : null;
}
