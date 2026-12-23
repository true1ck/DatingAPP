import { assertEquals } from "@std/assert";
import { type Entity, type Razorpay, RazorpayError } from "../_shared/razorpay.ts";
import { handleRefunds, type QueuedRefund, type RefundDeps } from "./handler.ts";

const queued = (attempts: number): QueuedRefund => ({
  refund_id: "ref-1",
  payment_id: "p",
  razorpay_payment_id: "pay_1",
  amount_paise: 39900,
  attempts,
});

function setUp(attempts: number, options: { existing?: Entity[]; error?: Error } = {}) {
  const calls: string[] = [];
  const api = {
    createRefund: (payment: string, amount: number, id: string) => {
      calls.push(`create ${payment} ${amount} ${id}`);
      return options.error
        ? Promise.reject(options.error)
        : Promise.resolve({ id: "rfnd_new", status: "pending" });
    },
    paymentRefunds: () => {
      calls.push("look");
      return Promise.resolve(options.existing ?? []);
    },
  } as unknown as Razorpay;
  const d: RefundDeps = {
    razorpay: api,
    claim: () => Promise.resolve([queued(attempts)]),
    apply: ({ refund }) => {
      calls.push(`apply ${refund.id} ${(refund.notes as { refund_id: string }).refund_id}`);
      return Promise.resolve("applied");
    },
    failed: (id, _error, final) => {
      calls.push(`failed ${id} ${final}`);
      return Promise.resolve();
    },
  };
  return { d, calls };
}

const made = { id: "rfnd_old", receipt: "ref-1", status: "processed" };

Deno.test("a first attempt just sends", async () => {
  const { d, calls } = setUp(1);
  assertEquals(await (await handleRefunds(d)).json(), { keys: true, sent: 1, failed: 0 });
  assertEquals(calls, ["create pay_1 39900 ref-1", "apply rfnd_new ref-1"]);
});

Deno.test("a retry looks first, so a lost answer never pays twice", async () => {
  const { d, calls } = setUp(2, { existing: [{ id: "rfnd_other" }, made] });
  await handleRefunds(d);
  assertEquals(calls, ["look", "apply rfnd_old ref-1"]);
});

Deno.test("a retry with nothing there sends", async () => {
  const { d, calls } = setUp(3, { existing: [{ id: "rfnd_other" }] });
  await handleRefunds(d);
  assertEquals(calls, ["look", "create pay_1 39900 ref-1", "apply rfnd_new ref-1"]);
});

Deno.test("refused as already refunded, but it was us", async () => {
  const error = new RazorpayError(400, "The payment has been fully refunded already");
  const { d, calls } = setUp(1, { error, existing: [made] });
  await handleRefunds(d);
  assertEquals(calls, ["create pay_1 39900 ref-1", "look", "apply rfnd_old ref-1"]);
});

Deno.test("only nothing-left-to-refund is given up; the rest is tried again", async () => {
  const gone = setUp(1, { error: new RazorpayError(400, "payment fully refunded already") });
  await handleRefunds(gone.d);
  assertEquals(gone.calls.at(-1), "failed ref-1 true");
  for (
    const error of [
      new RazorpayError(400, "Your account does not have enough balance"),
      new RazorpayError(500, "server error"),
      new RazorpayError(401, "Authentication failed"),
      new Error("timed out"),
    ]
  ) {
    const { d, calls } = setUp(1, { error });
    await handleRefunds(d);
    assertEquals(calls.at(-1), "failed ref-1 false");
  }
});

Deno.test("without keys nothing is claimed", async () => {
  const { d, calls } = setUp(1);
  d.razorpay = undefined;
  assertEquals(await (await handleRefunds(d)).json(), { keys: false });
  assertEquals(calls, []);
});
