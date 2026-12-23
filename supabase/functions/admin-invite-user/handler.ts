// An owner invites a colleague or a partner. The address is put on the
// invitation list first (the sign-up hook refuses any other), the account is
// created, and a sign-in link is mailed, or handed back when there is no mail.
import { AppError } from "../_shared/http.ts";

const ROLES = ["owner", "reviewer", "safety", "support", "analyst"] as const;
type Role = (typeof ROLES)[number];

export interface Account {
  id: string;
  has_phone: boolean;
  signed_in: boolean;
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
  await deps.invite(email);
  const userId = existing?.id ?? await deps.createAccount(email);
  const granted = await deps.grant(userId, {
    kind: kind as "staff" | "partner",
    role: kind === "staff" ? role : null,
    partnerId: kind === "partner" ? partnerId : null,
  });
  // Asking again for someone who never signed in sends a fresh link.
  if (granted === "already" && existing?.signed_in) {
    throw new AppError("already_member", "They already have that access.");
  }

  const link = `${site}/auth/callback?token_hash=${
    encodeURIComponent(await deps.token(email))
  }&type=magiclink`;
  if (!deps.mail) return { invited: true, link };
  try {
    await deps.mail(
      email,
      "Your Mila sign-in link",
      `You've been invited to Mila's ${kind} pages.\n\n` +
        `Open this link within an hour to sign in:\n${link}\n\n` +
        `Later, sign in with this email address at ${site}/login.\n` +
        `If you weren't expecting this, ignore it.`,
    );
  } catch (error) {
    console.error("invite_mail_failed", error instanceof Error ? error.message : "");
    return { invited: true, link };
  }
  return { invited: true };
}
