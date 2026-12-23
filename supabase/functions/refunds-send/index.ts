// POST /functions/v1/refunds-send, called by pg_cron while refunds wait.
import { requireCron } from "../_shared/cron.ts";
import { fromPostgres, serviceClient } from "../_shared/db.ts";
import { endpoint } from "../_shared/http.ts";
import { razorpay, razorpayFromEnv } from "../_shared/razorpay.ts";
import { handleRefunds, type RefundDeps } from "./handler.ts";

const db = serviceClient();
const account = razorpayFromEnv();

async function rpc<T>(name: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await db.rpc(name, args);
  if (error) throw fromPostgres(error);
  return data as T;
}

const deps: RefundDeps = {
  razorpay: account ? razorpay(account) : undefined,
  claim: () => rpc("claim_refunds", { p_limit: 10 }),
  apply: (event) => rpc("apply_payment_event", { p_event: event }),
  failed: (refundId, error, final) =>
    rpc("record_refund_failure", { p_refund_id: refundId, p_error: error, p_final: final }),
};

Deno.serve(endpoint(async (req) => {
  await requireCron(req, "refunds-send");
  return await handleRefunds(deps);
}));
