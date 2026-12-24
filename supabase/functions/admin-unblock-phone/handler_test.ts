import { assertEquals, assertRejects } from "@std/assert";
import { AppError } from "../_shared/http.ts";
import { indianMobile, unblock, type UnblockDeps } from "./handler.ts";

function fake() {
  const calls: string[][] = [];
  const deps: UnblockDeps = {
    hash: (phone) => Promise.resolve(`hash:${phone}`),
    unblock: (phone, hash, reason) => {
      calls.push([phone, hash, reason]);
      return Promise.resolve();
    },
  };
  return { deps, calls };
}

Deno.test("reads a number however it is typed", () => {
  for (const typed of ["98765 43210", "+91 98765-43210", "919876543210", "09876543210"]) {
    assertEquals(indianMobile(typed), "+919876543210");
  }
  for (const typed of ["1234567890", "98765", "+1 415 555 0100", 9876543210, undefined]) {
    assertEquals(indianMobile(typed), null);
  }
});

Deno.test("hashes the number the way it was blocked, and keeps the reason", async () => {
  const { deps, calls } = fake();
  assertEquals(await unblock({ phone: "9876543210", reason: " Wrong year " }, deps), {
    unblocked: true,
  });
  assertEquals(calls, [["+919876543210", "hash:+919876543210", "Wrong year"]]);
});

Deno.test("asks for a number and a reason before touching anything", async () => {
  const { deps, calls } = fake();
  await assertRejects(() => unblock({ phone: "12", reason: "Wrong year" }, deps), AppError);
  await assertRejects(() => unblock({ phone: "9876543210", reason: "no" }, deps), AppError);
  assertEquals(calls, []);
});
