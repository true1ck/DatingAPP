// POST /functions/v1/payments-create-order, by the member who is asked to pay.
import { fromPostgres, requireUser, serviceClient } from "../_shared/db.ts";
import { endpoint } from "../_shared/http.ts";
import { razorpay, razorpayFromEnv } from "../_shared/razorpay.ts";
import { handleCreateOrder, type Started } from "./handler.ts";

const db = serviceClient();
const account = razorpayFromEnv();

Deno.serve(endpoint(async (req) => {
  const userId = await requireUser(req, db);
  return await handleCreateOrder(req, {
    userId,
    keyId: account?.keyId,
    razorpay: account ? razorpay(account) : undefined,
    async reportKeys(present) {
      const { error } = await db.rpc("report_payment_keys", { p_present: present });
      if (error) throw fromPostgres(error);
    },
    async start(user, dateId) {
      const { data, error } = await db.rpc("start_date_payment", {
        p_user_id: user,
        p_date_id: dateId,
      });
      if (error) throw fromPostgres(error);
      return data as Started;
    },
    async recordOrder(paymentId, orderId) {
      const { data, error } = await db.rpc("record_payment_order", {
        p_payment_id: paymentId,
        p_order_id: orderId,
      });
      if (error) throw fromPostgres(error);
      return data as string;
    },
  });
}));
