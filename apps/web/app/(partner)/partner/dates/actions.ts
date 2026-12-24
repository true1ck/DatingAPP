"use server";

// A café saying it can't host a time (`partner_slot_cancel`, docs/api.md section 10).

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { FormState } from "@/components/action-form";
import { requirePartner } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { datesError } from "@/lib/partner/dates";
import { createClient } from "@/lib/supabase/server";

export async function cannotHost(_: FormState, data: FormData): Promise<FormState> {
  await requirePartner();
  const slot = String(data.get("slot_id") ?? "");
  const reason = String(data.get("reason") ?? "").trim();
  if (!isUuid(slot)) return { error: datesError("not_found")! };
  if (reason.length < 5 || reason.length > 500) {
    return { error: datesError("reason_required")!, fields: ["reason"] };
  }
  const supabase = await createClient();
  const { data: result, error } = await supabase.rpc("partner_slot_cancel", {
    slot_id: slot,
    reason,
  });
  if (error) return { error: datesError(rpcCode(error))! };
  const { dates_moved } = result as unknown as { dates_moved: number };
  revalidatePath("/partner/dates");
  redirect(`/partner/dates?done=${dates_moved > 0 ? "moved" : "removed"}`);
}
