"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { createClient } from "@/lib/supabase/server";

export async function acknowledgeAlert(formData: FormData) {
  await requireStaff();
  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_ack_alert", {
    alert_id: String(formData.get("alert_id")),
  });
  if (error) redirect(`/admin?error=${encodeURIComponent(rpcCode(error))}`);
  revalidatePath("/admin");
  redirect("/admin");
}
