/** What both invitation forms (staff and partner) share, around `admin-invite-user`. */
import { FunctionsHttpError } from "@supabase/supabase-js";

export type InviteState = {
  error?: string;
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
