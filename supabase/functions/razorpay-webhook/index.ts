// POST /functions/v1/razorpay-webhook, called by Razorpay.
import { fromPostgres, serviceClient } from "../_shared/db.ts";
import { endpoint } from "../_shared/http.ts";
import { handleRazorpayWebhook } from "./handler.ts";

const db = serviceClient();

Deno.serve(endpoint((req) =>
  handleRazorpayWebhook(req, {
    secret: Deno.env.get("RAZORPAY_WEBHOOK_SECRET"),
    async record(eventId, event) {
      const { data, error } = await db.rpc("record_payment_event", {
        p_event_id: eventId,
        p_event: event,
      });
      if (error) throw fromPostgres(error);
      return data as string;
    },
  })
));
