"use server";

import { paymentsError, type Payment } from "@/lib/admin/payments";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { moneyRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

export type PaymentSearchState = { error?: string; found?: Payment[] };

/** A search is posted, so that a phone number never lands in an address. */
export async function searchPayments(
  _: PaymentSearchState,
  data: FormData,
): Promise<PaymentSearchState> {
  await requireStaff(moneyRoles);
  const q = String(data.get("q") ?? "").trim();
  if (q.length < 2) return { error: paymentsError("too_short")! };
  const supabase = await createClient();
  const { data: found, error } = await supabase.rpc("admin_payments", { q });
  if (error) return { error: paymentsError(rpcCode(error))! };
  return { found: found as unknown as Payment[] };
}
