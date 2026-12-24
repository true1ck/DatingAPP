// An owner invites a colleague or a partner. The address is put on the
// invitation list first (the sign-up hook refuses any other), the account is
// created, and a sign-in link is mailed, or handed back when there is no mail.
// A partner's user who has signed in before gets a new link only when asked
// with resend.
import { AppError } from "../_shared/http.ts";

const ROLES = ["owner", "reviewer", "safety", "support", "analyst"] as const;
type Role = (typeof ROLES)[number];

export interface Account {
  id: string;
  has_phone: boolean;
  signed_in: boolean;
  /** The partner whose pages this address already opens. */
  partner_id?: string;
}

export interface InviteDeps {
  account(email: string): Promise<Account | null>;
  invite(email: string): Promise<void>;
  createAccount(email: string): Promise<string>;
  /** grant_access: 'already' when they had that access. */
  grant(
    userId: string,
    access: { kind: "staff" | "partner"; role: Role | null; partnerId: string | null },
  ): Promise<"granted" | "already">;
  /** A fresh single-use sign-in token for the account. */
  token(email: string): Promise<string>;
  siteUrl(): Promise<string>;
  /** The cafe or host a partner's user is being added to. */
  partnerName(partnerId: string): Promise<string | null>;
  /** Where to write with questions; empty when none is set. */
  supportEmail(): Promise<string>;
  /** Records that a new link was made for someone who had signed in before. */
  noteResend(userId: string): Promise<void>;
  /** Left out when no mail service is configured. */
  mail?: (to: string, subject: string, text: string) => Promise<void>;
}

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const address = /^[^\s@<>"',;]+@[^\s@<>"',;]+\.[^\s@<>"',;]+$/;

export async function invite(
  body: Record<string, unknown>,
  deps: InviteDeps,
): Promise<{ invited: true; link?: string }> {
  const email = typeof body.email === "string" ? body.email.trim().toLowerCase() : "";
  if (email.length > 254 || !address.test(email)) {
    throw new AppError("invalid_email", "Enter a full email address.");
  }
  const kind = body.kind;
  const role = ROLES.find((r) => r === body.role) ?? null;
  const partnerId = typeof body.partner_id === "string" && uuid.test(body.partner_id)
    ? body.partner_id
    : null;
  if (!(kind === "staff" && role) && !(kind === "partner" && partnerId)) {
    throw new AppError("invalid_request", "Choose a role, or a partner.");
  }
  const site = (await deps.siteUrl()).replace(/\/+$/, "");
  if (!site) {
    throw new AppError("site_url_missing", "Set the website's address first (site_url).");
  }

  const existing = await deps.account(email);
  if (existing?.has_phone) {
    // One login is one person's member account or their work account, not both.
    throw new AppError("already_member", "That address belongs to a member. Use a work address.");
  }
  if (kind === "partner" && existing?.partner_id && existing.partner_id !== partnerId) {
    // Checked here so that no link is made which would open the other one.
    throw new AppError(
      "other_partner",
      "That address already opens another partner's pages. Remove it there first.",
    );
  }
  await deps.invite(email);
  const userId = existing?.id ?? await deps.createAccount(email);
  const granted = await deps.grant(userId, {
    kind: kind as "staff" | "partner",
    role: kind === "staff" ? role : null,
    partnerId: kind === "partner" ? partnerId : null,
  });
  // Asking again for someone who never signed in sends a fresh link.
  const again = granted === "already" && existing?.signed_in === true;
  if (again && !(kind === "partner" && body.resend === true)) {
    throw new AppError("already_member", "They already have that access.");
  }

  const token = await deps.token(email);
  if (again) await deps.noteResend(userId);
  // The confirm page: the link works on whichever device the mail is read on.
  const link = `${site}/auth/confirm?token_hash=${encodeURIComponent(token)}&type=magiclink`;
  if (!deps.mail) return { invited: true, link };
  try {
    const host = kind === "partner" ? await deps.partnerName(partnerId!) : null;
    const support = await deps.supportEmail();
    await deps.mail(
      email,
      host ? `Your sign-in link for ${host} on Mila` : "Your Mila sign-in link",
      inviteText({ again, host, role, link, site, support }),
    );
  } catch (error) {
    console.error("invite_mail_failed", error instanceof Error ? error.message : "");
    return { invited: true, link };
  }
  return { invited: true };
}

/** The first thing a cafe hears from Mila: who wrote, why, and what to do. */
function inviteText(mail: {
  again: boolean;
  host: string | null;
  role: Role | null;
  link: string;
  site: string;
  support: string;
}): string {
  const { again, host, role, link, site, support } = mail;
  const pages = host
    ? `Mila's partner pages for ${host}`
    : role
    ? "Mila's admin pages"
    : "Mila's partner pages";
  return [
    again
      ? `Here is a new link to ${pages}.`
      : host
      ? `The Mila team has added this address to ${pages}.`
      : `The Mila team has given this address the ${role} role on ${pages}.`,
    host
      ? "Mila is a dating app for people 21 and over: one or two introductions a week, and a " +
        "first date at a café. Your pages are where you see bookings, run events, share your " +
        "invite link, check guests in and see your earnings."
      : null,
    `Open this link within an hour to sign in:\n${link}`,
    `After that it no longer works: go to ${site}/login, enter this email address and a new ` +
    "one is sent to you.",
    (support ? `Questions? Write to ${support}. ` : "") +
    "If you weren't expecting this, ignore it.",
  ].filter(Boolean).join("\n\n");
}
