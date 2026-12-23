"use server";

import { randomUUID } from "node:crypto";
import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { FormState } from "@/components/action-form";
import {
  fieldProblems,
  PHOTO_MAX_BYTES,
  pictureType,
  slotArgs,
  venueError,
  venueFields,
} from "@/lib/admin/venues";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { ownerOnly } from "@/lib/roles";
import type { AdminVenue, SlotsAdded } from "@/lib/rpc/venues";
import { createClient } from "@/lib/supabase/server";

// Every RPC checks the role again and writes the audit log; Storage lets only an
// owner write café pictures.

const failed = (error: { code?: string; message: string }): FormState => ({
  error: venueError(rpcCode(error))!,
});

const wrongFields = (fields: string[]): FormState => ({
  error: venueError("invalid_venue")!,
  problems: fieldProblems(fields),
  fields,
});

async function picked(data: FormData) {
  const file = data.get("photo");
  if (!(file instanceof File) || file.size === 0) return null;
  if (file.size > PHOTO_MAX_BYTES) return "wrong" as const;
  const bytes = Buffer.from(await file.arrayBuffer());
  const kind = pictureType(bytes);
  return kind ? { bytes, ...kind } : ("wrong" as const);
}

export async function saveVenue(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(ownerOnly);
  const { fields, wrong } = venueFields(data);
  const picture = await picked(data);
  if (picture === "wrong") wrong.push("photo");
  if (wrong.length > 0 || picture === "wrong") return wrongFields(wrong);

  const supabase = await createClient();
  // The area says which city the café is in.
  const area = await supabase
    .from("areas")
    .select("city_code")
    .eq("id", fields.area_id)
    .maybeSingle();
  if (area.error) return failed(area.error);
  if (!area.data) return wrongFields(["area_id"]);

  const removing = !picture && data.get("remove_photo") === "on";
  const saved = await supabase.rpc("admin_venue_save", {
    venue: { ...fields, city_code: area.data.city_code, ...(removing ? { photo_path: null } : {}) },
  });
  if (saved.error) {
    if (saved.error.message !== "invalid_venue") return failed(saved.error);
    // The hint lists the fields that are wrong.
    const hint: unknown = JSON.parse(saved.error.hint || "[]");
    return wrongFields(Array.isArray(hint) ? hint.map(String) : []);
  }
  const venue = saved.data as unknown as AdminVenue;
  const page = `/admin/venues/${venue.id}`;

  if (picture) {
    const path = `${venue.id}/${randomUUID()}.${picture.ext}`;
    const bucket = supabase.storage.from("venue-assets");
    const upload = await bucket.upload(path, picture.bytes, { contentType: picture.type });
    const stored = upload.error
      ? upload
      : await supabase.rpc("admin_venue_save", { venue: { id: venue.id, photo_path: path } });
    if (stored.error) {
      console.error("café picture failed", { message: stored.error.message });
      revalidatePath("/admin/venues", "layout");
      redirect(`${page}?error=photo_failed`);
    }
  }
  // The picture that was replaced or removed is of no more use.
  const old = String(data.get("old_photo") ?? "");
  if ((picture || removing) && old.startsWith(`${venue.id}/`)) {
    const { error } = await supabase.storage.from("venue-assets").remove([old]);
    if (error) console.error("old café picture kept", { message: error.message });
  }

  revalidatePath("/admin/venues", "layout");
  redirect(`${page}?notice=${fields.id ? "saved" : "created"}`);
}

export async function addTimes(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(ownerOnly);
  const venueId = String(data.get("venue_id") ?? "");
  if (!isUuid(venueId)) return { error: venueError("not_found")! };
  const args = slotArgs(data);
  if ("problems" in args) return { error: venueError("invalid_venue")!, problems: args.problems };

  const supabase = await createClient();
  const { data: result, error } = await supabase.rpc("admin_venue_slots_bulk", {
    venue_id: venueId,
    ...args,
  });
  if (error) return failed(error);

  const added = result as unknown as SlotsAdded;
  const query = new URLSearchParams({
    notice: "added",
    created: String(added.created),
    skipped: String(added.skipped),
    ...(added.free_next_7_days === null ? {} : { free: String(added.free_next_7_days) }),
  });
  revalidatePath("/admin/venues", "layout");
  redirect(`/admin/venues/${venueId}?${query}`);
}

export async function cancelTime(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(ownerOnly);
  const venueId = String(data.get("venue_id") ?? "");
  const slotId = String(data.get("slot_id") ?? "");
  if (!isUuid(venueId) || !isUuid(slotId)) return { error: venueError("not_found")! };
  const reason = String(data.get("reason") ?? "").trim();
  if (reason.length < 5 || reason.length > 500) {
    return { error: venueError("reason_required")!, fields: ["reason"] };
  }

  const supabase = await createClient();
  const { data: result, error } = await supabase.rpc("admin_slot_cancel", {
    slot_id: slotId,
    reason,
  });
  if (error) return failed(error);

  const { dates_moved } = result as unknown as { dates_moved: number };
  revalidatePath("/admin/venues", "layout");
  redirect(`/admin/venues/${venueId}?notice=cancelled&moved=${dates_moved}`);
}
