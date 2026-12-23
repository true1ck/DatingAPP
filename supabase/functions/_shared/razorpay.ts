// Razorpay, as far as we use it: orders, the payments on them and refunds.
// The request and response shapes are our reading of the vendor's pages and
// have not been tried against a live or test account; tools/fakes copies them.
import { type Env, processEnv, vendorUrl } from "./stage.ts";

export interface RazorpayAccount {
  keyId: string;
  keySecret: string;
  baseUrl: string;
}

/** Null unless both keys are set: then nobody is asked to pay. */
export function razorpayFromEnv(env: Env = processEnv): RazorpayAccount | null {
  const keyId = env("RAZORPAY_KEY_ID");
  const keySecret = env("RAZORPAY_KEY_SECRET");
  if (!keyId || !keySecret) return null;
  return {
    keyId,
    keySecret,
    baseUrl: vendorUrl("payments", "RAZORPAY_BASE_URL", "https://api.razorpay.com", env),
  };
}

/** A payment or refund as Razorpay sends it, cut down to what we keep. */
export type Entity = Record<string, unknown>;

export interface Order {
  id: string;
}

export class RazorpayError extends Error {
  constructor(readonly status: number, readonly description: string) {
    super(`razorpay ${status}: ${description}`);
  }
}

// Kept in the database and the event log. Addresses, phone numbers and card or
// UPI details are not.
const kept = [
  "id",
  "entity",
  "order_id",
  "payment_id",
  "amount",
  "amount_refunded",
  "currency",
  "status",
  "captured",
  "method",
  "receipt",
  "notes",
  "created_at",
  "error_code",
];

export function keptFields(entity: unknown): Entity | undefined {
  if (!entity || typeof entity !== "object") return undefined;
  return Object.fromEntries(
    Object.entries(entity as Entity).filter(([key]) => kept.includes(key)),
  );
}

export interface Razorpay {
  createOrder(order: {
    amountPaise: number;
    receipt: string;
    notes: Record<string, string>;
  }): Promise<Order>;
  ordersByReceipt(receipt: string): Promise<Order[]>;
  orderPayments(orderId: string): Promise<Entity[]>;
  createRefund(paymentId: string, amountPaise: number, refundId: string): Promise<Entity>;
  paymentRefunds(paymentId: string): Promise<Entity[]>;
  refund(refundId: string): Promise<Entity>;
}

export function razorpay(account: RazorpayAccount, fetchFn: typeof fetch = fetch): Razorpay {
  async function call(path: string, body?: unknown): Promise<Record<string, unknown>> {
    const response = await fetchFn(`${account.baseUrl}/v1${path}`, {
      method: body === undefined ? "GET" : "POST",
      headers: {
        authorization: `Basic ${btoa(`${account.keyId}:${account.keySecret}`)}`,
        ...(body === undefined ? {} : { "content-type": "application/json" }),
      },
      body: body === undefined ? undefined : JSON.stringify(body),
      signal: AbortSignal.timeout(8_000),
    });
    const answer = await response.json().catch(() => null);
    if (!response.ok || !answer || typeof answer !== "object") {
      // Only Razorpay's own description, which can't hold our keys.
      const description = (answer as { error?: { description?: unknown } } | null)?.error
        ?.description;
      throw new RazorpayError(response.status, String(description ?? "unreadable answer"));
    }
    return answer as Record<string, unknown>;
  }
  const items = async (path: string): Promise<Entity[]> =>
    ((await call(path)).items as unknown[] ?? []).map((item) => keptFields(item)!);

  return {
    async createOrder({ amountPaise, receipt, notes }) {
      const order = await call("/orders", {
        amount: amountPaise,
        currency: "INR",
        receipt,
        payment_capture: 1,
        notes,
      });
      if (typeof order.id !== "string") throw new RazorpayError(502, "no order id");
      return { id: order.id };
    },
    async ordersByReceipt(receipt) {
      return (await items(`/orders?receipt=${encodeURIComponent(receipt)}`))
        .filter((o) => o.receipt === receipt)
        .map((o) => ({ id: String(o.id) }));
    },
    orderPayments: (orderId) => items(`/orders/${encodeURIComponent(orderId)}/payments`),
    async createRefund(paymentId, amountPaise, refundId) {
      // Our refund id travels with it, so a retry can find what was already made.
      return keptFields(
        await call(`/payments/${encodeURIComponent(paymentId)}/refund`, {
          amount: amountPaise,
          receipt: refundId,
          notes: { refund_id: refundId },
        }),
      )!;
    },
    paymentRefunds: (paymentId) => items(`/payments/${encodeURIComponent(paymentId)}/refunds`),
    async refund(refundId) {
      return keptFields(await call(`/refunds/${encodeURIComponent(refundId)}`))!;
    },
  };
}
