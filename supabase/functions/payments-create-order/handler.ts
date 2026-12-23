// Starts paying for a date: one payment row and one Razorpay order, however
// often it is asked. Nothing here marks anything paid.
import { AppError, json, readJson } from "../_shared/http.ts";
import type { Razorpay } from "../_shared/razorpay.ts";

/** What start_date_payment returns. */
export interface Started {
  payment_id: string;
  order_id: string | null;
  amount_paise: number;
  pay_by: string;
  date_id: string;
  description: string;
  contact: string | null;
  email: string | null;
}

export interface OrderDeps {
  userId: string;
  keyId: string | undefined;
  /** Left out unless both keys are set. */
  razorpay?: Razorpay;
  reportKeys(present: boolean): Promise<void>;
  start(userId: string, dateId: string): Promise<Started>;
  /** Keeps the first order made and returns that one. */
  recordOrder(paymentId: string, orderId: string): Promise<string>;
}

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const unavailable = () =>
  new AppError("payments_unavailable", "Payments are not available right now.", 503, true);

export async function handleCreateOrder(req: Request, deps: OrderDeps): Promise<Response> {
  const dateId = (await readJson(req)).date_id;
  if (typeof dateId !== "string" || !uuid.test(dateId)) {
    throw new AppError("invalid_request", "date_id is required.");
  }
  if (!deps.razorpay || !deps.keyId) {
    await deps.reportKeys(false);
    throw unavailable();
  }
  let started: Started;
  try {
    started = await deps.start(deps.userId, dateId);
  } catch (error) {
    if (error instanceof AppError && error.code === "not_payer") {
      throw new AppError(error.code, error.message, 403);
    }
    if (error instanceof AppError && error.code === "payments_unavailable") throw unavailable();
    throw error;
  }

  let orderId = started.order_id;
  if (!orderId) {
    let made: string;
    try {
      made = (await deps.razorpay.createOrder({
        amountPaise: started.amount_paise,
        receipt: started.payment_id,
        notes: { payment_id: started.payment_id, date_id: started.date_id },
      })).id;
    } catch (error) {
      console.error("order_not_created", error instanceof Error ? error.message : "");
      throw unavailable();
    }
    orderId = await deps.recordOrder(started.payment_id, made);
  }

  return json({
    payment_id: started.payment_id,
    order_id: orderId,
    amount_paise: started.amount_paise,
    currency: "INR",
    key_id: deps.keyId,
    name: "Mila",
    description: started.description,
    prefill: {
      contact: started.contact ?? "",
      ...(started.email ? { email: started.email } : {}),
    },
    pay_by: started.pay_by,
  });
}
