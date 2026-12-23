// POST /functions/v1/payments-reconcile, called by pg_cron every five minutes.
import { requireCron } from "../_shared/cron.ts";
import { fromPostgres, serviceClient } from "../_shared/db.ts";
import { endpoint } from "../_shared/http.ts";
import { razorpay, razorpayFromEnv } from "../_shared/razorpay.ts";
import { handleReconcile, type ReconcileDeps } from "./handler.ts";

const db = serviceClient();
const account = razorpayFromEnv();

async function rpc<T>(name: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await db.rpc(name, args);
  if (error) throw fromPostgres(error);
  return data as T;
}

const deps: ReconcileDeps = {
  razorpay: account ? razorpay(account) : undefined,
  reportKeys: (present) => rpc("report_payment_keys", { p_present: present }),
  claimPayments: () => rpc("claim_payment_checks", { p_limit: 25 }),
  claimRefunds: () => rpc("claim_refund_checks", { p_limit: 25 }),
  recordOrder: (paymentId, orderId) =>
    rpc("record_payment_order", { p_payment_id: paymentId, p_order_id: orderId }),
  apply: (event) => rpc("apply_payment_event", { p_event: event }),
};

Deno.serve(endpoint(async (req) => {
  await requireCron(req, "payments-reconcile");
  return await handleReconcile(deps);
}));
