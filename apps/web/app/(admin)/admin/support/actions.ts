"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { FormState } from "@/components/action-form";
import { supportError, supportView } from "@/lib/admin/support";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { supportRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

const field = (data: FormData, name: string) => String(data.get(name) ?? "").trim();

/** Back to the page and tab the form was on, with what happened. */
function back(data: FormData, result: Record<string, string>): never {
  revalidatePath("/admin/support");
  // An appeal can also be answered from the list of bans.
  if (data.get("back") === "bans") redirect(`/admin/safety/bans?${new URLSearchParams(result)}`);
  const view = supportView(data.get("show"));
  const query = new URLSearchParams(view === "all" ? result : { ...result, show: view });
  redirect(`/admin/support?${query}`);
}

/** The words for an error here, where "not allowed" means this one isn't yours. */
const refusal = (code: string) =>
  code === "not_allowed" ? "Support answers this one." : supportError(code)!;

export async function replyToMessage(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(supportRoles);
  const id = field(data, "request_id");
  if (!isUuid(id)) return { error: supportError("not_found")! };
  const text = field(data, "text");
  if (!text) return { error: supportError("too_short")!, fields: ["text"] };
  const close = data.get("close") === "yes";
  const seen = Number.parseInt(field(data, "seen"), 10);
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_support_reply", {
    request_id: id,
    text,
    close,
    // How much of the thread was on the screen, so nothing new goes unread.
    seen_replies: Number.isInteger(seen) ? seen : undefined,
  });
  if (error) return { error: refusal(rpcCode(error)) };
  back(data, { done: close ? "closed" : "replied" });
}

export async function closeMessage(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(supportRoles);
  const id = field(data, "request_id");
  if (!isUuid(id)) return { error: supportError("not_found")! };
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_support_close", {
    request_id: id,
    reason: field(data, "note"),
  });
  if (error) return { error: refusal(rpcCode(error)) };
  back(data, { done: "closed_only" });
}

/** Says who is answering, so that two people don't send two replies. */
export async function claimMessage(data: FormData) {
  await requireStaff(supportRoles);
  const id = field(data, "request_id");
  if (!isUuid(id)) redirect("/admin/support");
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_claim", {
    kind: "support",
    item_id: id,
    take_over: data.get("take_over") === "yes",
  });
  back(data, error ? { error: rpcCode(error) } : { done: "claimed" });
}
