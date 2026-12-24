/** What both invitation forms (staff and partner) share, around `admin-invite-user`. */
import { FunctionsHttpError } from "@supabase/supabase-js";

export type InviteState = {
  error?: string;
  /** Where to put right what stopped it. */
  fix?: { href: string; label: string };
  /** `link` is set when no mail could be sent: it is shown once and not kept. */
  invited?: { email: string; link: string | null };
};

/** The code in a function's `{error: {code}}` answer. */
export async function functionCode(error: unknown): Promise<string> {
  if (error instanceof FunctionsHttpError) {
    const body = await (error.context as Response).json().catch(() => null);
    if (typeof body?.error?.code === "string") return body.error.code;
  }
  console.error("admin-invite-user failed", {
    message: error instanceof Error ? error.message : "",
  });
  return "server";
}

/** The setting an invitation can't be made without. */
export function inviteFix(code: string): InviteState["fix"] {
  return code === "site_url_missing"
    ? { href: "/admin/config/site_url", label: "Set the website's address" }
    : undefined;
}
