// Every five minutes: report whether the keys are there, ask Razorpay about
// orders whose webhook may not have come, and about refunds it hasn't finished.
import { json } from "../_shared/http.ts";
import type { Entity, Razorpay } from "../_shared/razorpay.ts";

export interface ReconcileDeps {
  /** Left out unless both keys are set. */
  razorpay?: Razorpay;
  reportKeys(present: boolean): Promise<void>;
  claimPayments(): Promise<{ payment_id: string; order_id: string | null }[]>;
  claimRefunds(): Promise<{ refund_id: string; razorpay_refund_id: string }[]>;
  recordOrder(paymentId: string, orderId: string): Promise<string>;
  apply(event: { payment?: Entity; refund?: Entity }): Promise<string>;
}

const message = (error: unknown) => error instanceof Error ? error.message : "";

export async function handleReconcile(deps: ReconcileDeps): Promise<Response> {
  const api = deps.razorpay;
  await deps.reportKeys(Boolean(api));
  if (!api) return json({ keys: false });
  const totals = { keys: true, orders: 0, refunds: 0, failed: 0 };

  for (const payment of await deps.claimPayments()) {
    try {
      let orderId = payment.order_id;
      if (!orderId) {
        // Made just before we could store its id.
        const found = (await api.ordersByReceipt(payment.payment_id))[0];
        if (!found) continue;
        orderId = await deps.recordOrder(payment.payment_id, found.id);
      }
      for (const entity of await api.orderPayments(orderId)) {
        const status = String(entity.status);
        if (!["authorized", "captured", "refunded"].includes(status)) continue;
        await deps.apply({ payment: entity });
        if (Number(entity.amount_refunded) > 0) {
          for (const refund of await api.paymentRefunds(String(entity.id))) {
            await deps.apply({ refund });
          }
        }
      }
      totals.orders += 1;
    } catch (error) {
      console.error("order_not_checked", message(error));
      totals.failed += 1;
    }
  }

  for (const refund of await deps.claimRefunds()) {
    try {
      await deps.apply({ refund: await api.refund(refund.razorpay_refund_id) });
      totals.refunds += 1;
    } catch (error) {
      console.error("refund_not_checked", message(error));
      totals.failed += 1;
    }
  }
  return json(totals);
}
