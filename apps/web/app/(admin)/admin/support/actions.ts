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

export async function replyToMessage(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(supportRoles);
  const id = String(data.get("request_id") ?? "");
  if (!isUuid(id)) return { error: supportError("not_found")! };
  const text = String(data.get("text") ?? "").trim();
  if (!text) return { error: supportError("too_short")!, fields: ["text"] };
  const close = data.get("close") === "yes";
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_support_reply", { request_id: id, text, close });
  if (error) return { error: supportError(rpcCode(error))! };
  const view = supportView(data.get("show"));
  revalidatePath("/admin/support");
  redirect(`/admin/support?done=${close ? "closed" : "replied"}${view === "all" ? "" : `&show=${view}`}`);
}
