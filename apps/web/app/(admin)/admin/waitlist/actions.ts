"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { FormState } from "@/components/action-form";
import { waitlistError } from "@/lib/admin/waitlist";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { ownerOnly } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

/** Lets one person in, whatever the balance rule says. */
export async function admitOne(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(ownerOnly);
  const id = String(data.get("waitlist_id") ?? "");
  if (!isUuid(id)) return { error: waitlistError("not_found")! };
  const supabase = await createClient();
  const { data: answer, error } = await supabase.rpc("admin_admit_one", { waitlist_id: id });
  if (error) return { error: waitlistError(rpcCode(error))! };
  revalidatePath("/admin/waitlist");
  const reply = (answer ?? {}) as { told?: string; user_id?: string | null };
  const query = new URLSearchParams({
    city: String(data.get("city") ?? ""),
    done: "admitted",
    told: reply.told ?? "",
    ...(reply.user_id ? { member: reply.user_id } : {}),
  });
  redirect(`/admin/waitlist?${query}`);
}
