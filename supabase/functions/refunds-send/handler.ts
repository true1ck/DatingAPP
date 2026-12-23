// Sends queued refunds to Razorpay. Each carries our refund id, and a retry
// first looks whether the last attempt got through, so a lost answer can't pay
// anyone twice.
import { json } from "../_shared/http.ts";
import { type Entity, type Razorpay, RazorpayError } from "../_shared/razorpay.ts";

export interface QueuedRefund {
  refund_id: string;
  payment_id: string;
  razorpay_payment_id: string;
  amount_paise: number;
  attempts: number;
}

export interface RefundDeps {
  /** Left out unless both keys are set: the refunds wait. */
  razorpay?: Razorpay;
  claim(): Promise<QueuedRefund[]>;
  apply(event: { refund: Entity }): Promise<string>;
  failed(refundId: string, error: string, final: boolean): Promise<void>;
}

const ours = (refund: Entity, id: string) =>
  refund.receipt === id || (refund.notes as { refund_id?: unknown } | undefined)?.refund_id === id;

async function send(api: Razorpay, queued: QueuedRefund): Promise<Entity> {
  const lookUp = async () =>
    (await api.paymentRefunds(queued.razorpay_payment_id)).find((r) => ours(r, queued.refund_id));
  if (queued.attempts > 1) {
    const made = await lookUp();
    if (made) return made;
  }
  try {
    return await api.createRefund(
      queued.razorpay_payment_id,
      queued.amount_paise,
      queued.refund_id,
    );
  } catch (error) {
    // "Already refunded" can mean we did it and lost the answer.
    if (error instanceof RazorpayError && error.status === 400) {
      const made = await lookUp();
      if (made) return made;
    }
    throw error;
  }
}

export async function handleRefunds(deps: RefundDeps): Promise<Response> {
  const api = deps.razorpay;
  if (!api) return json({ keys: false });
  const totals = { keys: true, sent: 0, failed: 0 };
  // One at a time, and few enough to finish within the claim's two minutes.
  for (const queued of await deps.claim()) {
    try {
      const refund = await send(api, queued);
      await deps.apply({
        refund: { ...refund, notes: { refund_id: queued.refund_id } },
      });
      totals.sent += 1;
    } catch (error) {
      const text = error instanceof Error ? error.message : "unknown";
      console.error("refund_not_sent", text);
      // Only "nothing left to refund" is certain never to work. Anything else,
      // a balance too low included, is tried again and reported.
      const final = error instanceof RazorpayError && error.status === 400 &&
        /fully refunded/i.test(error.description);
      await deps.failed(queued.refund_id, text, final);
      totals.failed += 1;
    }
  }
  return json(totals);
}
