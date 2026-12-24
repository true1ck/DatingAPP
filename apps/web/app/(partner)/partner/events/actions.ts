"use server";

// A host's events (docs/api.md, section 10). Each RPC finds the partner from the
// session, so another host's event can't be named here.

import { randomUUID } from "node:crypto";
import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { FormState } from "@/components/action-form";
import { PHOTO_MAX_BYTES, pictureType } from "@/lib/admin/venues";
import { requirePartner } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { findEvent } from "@/lib/partner/data";
import {
  DEFAULT_MIN_AGE,
  eventFromForm,
  eventProblems,
  partnerEventError,
  savedAs,
} from "@/lib/partner/events";
import type { PartnerEvent } from "@/lib/rpc/partners";
import { getPublicConfig } from "@/lib/rpc/public";
import { createClient } from "@/lib/supabase/server";

type RpcError = { code?: string; message: string; hint?: string | null; details?: string | null };

const field = (data: FormData, name: string) => String(data.get(name) ?? "").trim();

const minAge = async () => (await getPublicConfig())?.min_join_age ?? DEFAULT_MIN_AGE;

const wrongFields = (fields: string[], youngest?: number): FormState => {
  const { problems, inputs } = eventProblems(fields, youngest);
  return { error: partnerEventError("invalid_event")!, problems, fields: inputs };
};

function refused(error: RpcError, youngest?: number): FormState {
  // The hint lists the fields.
  const hint: unknown = JSON.parse(error.hint?.startsWith("[") ? error.hint : "[]");
  const fields = Array.isArray(hint) ? hint.map(String) : [];
  if (error.message === "contains_contact_details") {
    // The database's sentence names the words to take out: they are the host's own.
    return { error: error.details || partnerEventError(error.message)!, fields };
  }
  if (error.message === "invalid_event") {
    // An empty list is the limit on waiting events.
    return fields.length > 0
      ? wrongFields(fields, youngest)
      : { error: partnerEventError("too_many")! };
  }
  return { error: partnerEventError(rpcCode(error))! };
}

async function picked(data: FormData) {
  const file = data.get("photo");
  if (!(file instanceof File) || file.size === 0) return null;
  if (file.size > PHOTO_MAX_BYTES) return "wrong" as const;
  const bytes = Buffer.from(await file.arrayBuffer());
  const kind = pictureType(bytes);
  return kind ? { bytes, ...kind } : ("wrong" as const);
}

export async function saveEvent(_: FormState, data: FormData): Promise<FormState> {
  await requirePartner();
  const id = field(data, "event_id");
  if (id && !isUuid(id)) return { error: partnerEventError("not_found")! };
  const submit = data.get("intent") === "submit";
  const youngest = await minAge();
  const { event, wrong } = eventFromForm(data, { submit, minAge: youngest });
  const picture = await picked(data);
  if (picture === "wrong") wrong.push("image_path");
  if (wrong.length > 0 || picture === "wrong") return wrongFields(wrong, youngest);

  const supabase = await createClient();
  const removing = !picture && data.get("remove_photo") === "on";
  // With a new picture the event is stored as a draft first: the picture goes
  // into the event's own folder, and only then is the event sent.
  const first = await supabase.rpc("partner_event_save", {
    event: {
      ...event,
      ...(id ? { event_id: id } : {}),
      ...(removing ? { image_path: null } : {}),
    },
    submit: picture ? false : submit,
  });
  if (first.error) return refused(first.error, youngest);
  let saved = first.data as unknown as PartnerEvent;
  revalidatePath("/partner", "layout");

  if (picture) {
    const path = `${saved.event_id}/${randomUUID()}.${picture.ext}`;
    const upload = await supabase.storage
      .from("event-assets")
      .upload(path, picture.bytes, { contentType: picture.type });
    const stored = upload.error
      ? upload
      : await supabase.rpc("partner_event_save", {
          event: { event_id: saved.event_id, image_path: path },
          submit,
        });
    if (stored.error) {
      console.error("event picture failed", { message: stored.error.message });
      redirect(`/partner/events/${saved.event_id}/edit?error=photo_failed`);
    }
    saved = (stored as { data: unknown }).data as PartnerEvent;
  }
  redirect(`/partner/events/${saved.event_id}?done=${savedAs(saved, submit)}`);
}

/** Sends a stored draft as it is. */
export async function sendEvent(_: FormState, data: FormData): Promise<FormState> {
  await requirePartner();
  const id = field(data, "event_id");
  if (!isUuid(id)) return { error: partnerEventError("not_found")! };
  const supabase = await createClient();
  const { data: saved, error } = await supabase.rpc("partner_event_save", {
    event: { event_id: id },
    submit: true,
  });
  if (error) return refused(error);
  revalidatePath("/partner", "layout");
  redirect(`/partner/events/${id}?done=${savedAs(saved as unknown as PartnerEvent, true)}`);
}

/** Gives up a change to a live event: saving what members see now drops it. */
export async function dropChange(_: FormState, data: FormData): Promise<FormState> {
  await requirePartner();
  const id = field(data, "event_id");
  const live = isUuid(id) ? await findEvent(id) : undefined;
  if (!live) return { error: partnerEventError("not_found")! };
  if (live.status !== "live") return { error: partnerEventError("not_editable")! };
  const supabase = await createClient();
  const { error } = await supabase.rpc("partner_event_save", {
    event: {
      event_id: live.event_id,
      title: live.title,
      description: live.description,
      venue_id: live.venue_id,
      starts_at: live.starts_at,
      ends_at: live.ends_at,
      capacity: live.capacity,
      age_min: live.age_min,
      age_max: live.age_max,
      target_women_share: live.target_women_share,
      price_paise: live.price_paise,
      image_path: live.image_path,
    },
    submit: false,
  });
  if (error) return refused(error);
  revalidatePath("/partner", "layout");
  redirect(`/partner/events/${id}?done=dropped`);
}

export async function cancelEvent(_: FormState, data: FormData): Promise<FormState> {
  await requirePartner();
  const id = field(data, "event_id");
  if (!isUuid(id)) return { error: partnerEventError("not_found")! };
  const reason = field(data, "reason");
  if (reason.length < 3 || reason.length > 300) {
    return { error: partnerEventError("reason_required")!, fields: ["reason"] };
  }
  const supabase = await createClient();
  const { error } = await supabase.rpc("partner_event_cancel", { event_id: id, reason });
  if (error) return { error: partnerEventError(rpcCode(error))! };
  revalidatePath("/partner", "layout");
  redirect(`/partner/events/${id}?done=cancelled`);
}
