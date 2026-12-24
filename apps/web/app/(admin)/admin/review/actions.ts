"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import type { FormState } from "@/components/action-form";
import { decidedWords, reviewError, type Decided } from "@/lib/admin/review";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { reviewerRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

const field = (data: FormData, name: string) => String(data.get(name) ?? "").trim();

const profilePath = (id: string, extra: Record<string, string> = {}) =>
  `/admin/review?${new URLSearchParams({ id, ...extra })}`;

export async function decideProfile(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(reviewerRoles);
  const userId = field(data, "user_id");
  const decision = field(data, "decision");
  if (!isUuid(userId)) return { error: reviewError("not_found")! };
  // A final refusal takes its own tick, so one stray press can't make it.
  if (decision === "reject" && data.get("final") !== "yes") {
    return { error: "Tick the box under the buttons to reject for good.", fields: ["final"] };
  }
  const supabase = await createClient();
  // The database checks the role again and writes the audit log.
  const { error } = await supabase.rpc("admin_review_profile", {
    user_id: userId,
    decision,
    reason: field(data, "reason"),
    seen_edits: field(data, "seen_edits") || undefined,
  });
  if (error) {
    const code = rpcCode(error);
    // The page is drawn again, with what they say now.
    if (code === "changed") revalidatePath("/admin/review");
    if (code !== "not_pending") return { error: reviewError(code)! };
    // Say whose it was: the next profile may look much the same.
    const decided = await supabase.rpc("admin_review_decided", { user_id: userId });
    const words = decided.error ? null : decidedWords(decided.data as unknown as Decided);
    return {
      error: `${words ?? reviewError(code)} Nothing you typed here was sent.`,
      link: { href: "/admin/review", label: "Go to the next profile" },
    };
  }
  revalidatePath("/admin/review");
  redirect(`/admin/review?done=${userId}`);
}

/** Says who is looking, so that two reviewers don't work the same profile. */
export async function claimProfile(data: FormData) {
  await requireStaff(reviewerRoles);
  const userId = field(data, "user_id");
  if (!isUuid(userId)) redirect("/admin/review");
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_claim", {
    kind: "review",
    item_id: userId,
    take_over: data.get("take_over") === "yes",
  });
  revalidatePath("/admin/review");
  redirect(profilePath(userId, error ? { error: rpcCode(error) } : {}));
}

export async function sendToSafety(_: FormState, data: FormData): Promise<FormState> {
  await requireStaff(reviewerRoles);
  const userId = field(data, "user_id");
  if (!isUuid(userId)) return { error: reviewError("not_found")! };
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_review_flag", {
    user_id: userId,
    category: field(data, "category"),
    note: field(data, "note"),
  });
  if (error) {
    const code = rpcCode(error);
    return { error: code === "reason_required" ? "Say why, in 5 to 500 characters." : reviewError(code)! };
  }
  revalidatePath("/admin/review");
  redirect(profilePath(userId, { flagged: "1" }));
}
