"use server";

// Check-in at the door (docs/api.md section 10). The answer
// comes back to the page; no name or code goes into an address.

import { revalidatePath } from "next/cache";
import { requirePartner } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import {
  admitted,
  refused,
  refusedGuest,
  ticketCode,
  type DoorResult,
} from "@/lib/partner/door";
import type { CheckedIn } from "@/lib/rpc/partners";
import { createClient } from "@/lib/supabase/server";

export type DoorState = {
  result?: DoorResult;
  /** A code that was turned away, to leave in the box. */
  code?: string;
};

export async function checkIn(_: DoorState, data: FormData): Promise<DoorState> {
  await requirePartner();
  const event = String(data.get("event_id") ?? "");
  const typed = String(data.get("code") ?? "").slice(0, 64);
  const code = ticketCode(typed);
  if (!isUuid(event)) return { result: refused("not_found") };
  if (!code) return { result: refused("unreadable"), code: typed };
  const supabase = await createClient();
  const { data: guest, error } = await supabase.rpc("partner_check_in", {
    event_id: event,
    ticket_code: code,
  });
  if (error) return { result: refused(rpcCode(error)), code };
  revalidatePath("/partner", "layout");
  return { result: admitted(guest as unknown as CheckedIn) };
}

/** For a phone that is flat or left at home: the host picks the guest off the list. */
export async function checkInGuest(_: DoorState, data: FormData): Promise<DoorState> {
  await requirePartner();
  const event = String(data.get("event_id") ?? "");
  const guest = String(data.get("guest_ref") ?? "").slice(0, 64);
  if (!isUuid(event) || !guest) return { result: refusedGuest("not_found") };
  const supabase = await createClient();
  const { data: admittedGuest, error } = await supabase.rpc("partner_check_in_guest", {
    event_id: event,
    guest_ref: guest,
  });
  if (error) return { result: refusedGuest(rpcCode(error)) };
  revalidatePath("/partner", "layout");
  return { result: admitted(admittedGuest as unknown as CheckedIn) };
}
