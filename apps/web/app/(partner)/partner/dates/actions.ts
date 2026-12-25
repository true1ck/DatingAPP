"use server";

// A café saying it can't host a time, or whole days (`partner_slot_cancel`,
// `partner_days_close`, docs/api.md section 10).

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { FormState } from "@/components/action-form";
import type { CloseState } from "@/components/close-days-form";
import { requirePartner } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import {
  closedWords,
  closesAnything,
  closingWords,
  datesError,
  type DaysHeld,
} from "@/lib/partner/dates";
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

/**
 * Shut for a holiday: every time on those days, with one reason. The first press
 * answers with what those days hold; only a second, for the same, closes them.
 */
export async function closeDays(_: CloseState, data: FormData): Promise<CloseState> {
  await requirePartner();
  const first = String(data.get("first_day") ?? "");
  const last = String(data.get("last_day") ?? "") || first;
  const reason = String(data.get("reason") ?? "").trim();
  const day = /^\d{4}-\d{2}-\d{2}$/;
  if (!day.test(first) || !day.test(last)) {
    return { error: datesError("invalid_days")!, fields: ["first_day", "last_day"] };
  }
  if (reason.length < 5 || reason.length > 500) {
    return { error: datesError("reason_required")!, fields: ["reason"] };
  }
  const supabase = await createClient();
  const looked = await supabase.rpc("partner_days_preview", { first_day: first, last_day: last });
  if (looked.error) return { error: datesError(rpcCode(looked.error))! };
  const held = looked.data as unknown as DaysHeld;
  if (!closesAnything(held)) return { error: closedWords(0, 0) };
  const seen = [first, last, held.times, held.booked, held.being_booked]
    .concat((held.events ?? []).map((e) => e.event_id))
    .join("|");
  // Only what was shown is closed: a booking made since gets shown first.
  if (data.get("confirm") !== "yes" || data.get("seen") !== seen) {
    return { preview: { lines: closingWords(held, first, last), seen } };
  }
  const { data: result, error } = await supabase.rpc("partner_days_close", {
    first_day: first,
    last_day: last,
    reason,
  });
  if (error) return { error: datesError(rpcCode(error))! };
  const { times, dates_moved, events } = result as unknown as {
    times: number;
    dates_moved: number;
    events?: number;
  };
  revalidatePath("/partner/dates");
  redirect(
    `/partner/dates?closed=${Number(times)}&moved=${Number(dates_moved)}&events=${Number(events ?? 0)}`,
  );
}
