"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { FormState } from "@/components/action-form";
import { matchError } from "@/lib/admin/matches";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { reviewerRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

export async function createIntro(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(reviewerRoles);
  const text = (name: string) => String(data.get(name) ?? "").trim();
  const [a, b, noteA, noteB] = [text("a"), text("b"), text("note_for_a"), text("note_for_b")];
  if (!isUuid(a) || !isUuid(b)) return { error: matchError("not_found")! };
  if (!noteA || !noteB) {
    return {
      error: matchError("note_required")!,
      fields: [noteA ? null : "note_for_a", noteB ? null : "note_for_b"].filter((f) => f !== null),
    };
  }
  if (data.get("confirm") !== "on") {
    return { error: "Tick the box to say you want it sent now.", fields: ["confirm"] };
  }

  const supabase = await createClient();
  // The database checks the role and every matching rule, and writes the audit log.
  const { error } = await supabase.rpc("admin_create_intro", {
    a_id: a,
    b_id: b,
    note_for_a: noteA,
    note_for_b: noteB,
  });
  if (error) {
    const code = rpcCode(error);
    // For a broken matching rule the database says which, in words meant to be shown.
    const why = code === "invalid_pair" && error.details ? [error.details] : undefined;
    return { error: matchError(code)!, problems: why };
  }
  revalidatePath("/admin/matches");
  const query = new URLSearchParams({ city: text("city"), run: text("run"), notice: "introduced" });
  redirect(`/admin/matches/introduce?${query}`);
}
