"use server";

// Owners only. The database checks again, and keeps who sent what to how many.

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { BreachState } from "@/components/breach-form";
import {
  breachError,
  previewLines,
  previewWarnings,
  seenKey,
  splitPeople,
  type BreachPreview,
} from "@/lib/admin/breach";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { ownerOnly } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

const field = (data: FormData, name: string) => String(data.get(name) ?? "").trim();

export async function breachNotice(_: BreachState, data: FormData): Promise<BreachState> {
  await requireStaff(ownerOnly);
  const subject = field(data, "subject");
  const message = field(data, "message").replaceAll("\r", "");
  const people = field(data, "audience") === "list" ? splitPeople(field(data, "people")) : null;
  if (subject.length < 5 || subject.length > 80) {
    return { error: breachError("bad_subject")!, fields: ["subject"] };
  }
  if (message.length < 40 || message.length > 1500) {
    return { error: breachError("bad_message")!, fields: ["message"] };
  }
  if (people?.length === 0) return { error: breachError("nobody")!, fields: ["people"] };

  const supabase = await createClient();
  const looked = await supabase.rpc("admin_breach_preview", people ? { people } : {});
  if (looked.error) return { error: breachError(rpcCode(looked.error))! };
  const preview = looked.data as unknown as BreachPreview;
  if (preview.members === 0) return { error: breachError("nobody")!, fields: ["people"] };
  const seen = seenKey(subject, message, people, preview);
  // Only what was shown is sent.
  if (data.get("confirm") !== "yes" || data.get("seen") !== seen) {
    return {
      preview: {
        lines: previewLines(preview),
        warnings: previewWarnings(preview),
        text: `${message}${preview.contact_line}`,
        seen,
        members: preview.members,
      },
    };
  }
  const { error } = await supabase.rpc("admin_breach_send", {
    subject,
    message,
    ...(people ? { people } : {}),
  });
  if (error) return { error: breachError(rpcCode(error))! };
  revalidatePath("/admin/breach");
  redirect("/admin/breach?done=sent");
}

export async function retryNotice(data: FormData) {
  await requireStaff(ownerOnly);
  const id = field(data, "notice_id");
  if (!isUuid(id)) redirect("/admin/breach");
  const supabase = await createClient();
  const { data: count, error } = await supabase.rpc("admin_breach_retry", { notice_id: id });
  if (error) redirect(`/admin/breach?error=${encodeURIComponent(rpcCode(error))}`);
  revalidatePath("/admin/breach");
  redirect(`/admin/breach?done=${count ? "retried" : "none"}`);
}
