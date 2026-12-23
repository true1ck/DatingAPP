import { assertEquals, assertRejects } from "@std/assert";
import { AppError } from "../_shared/http.ts";
import { requestExport } from "./handler.ts";

Deno.test("passes the request on with the public address", async () => {
  const seen: unknown[] = [];
  const result = await requestExport("u1", "https://api.example", {
    request: (...args) => {
      seen.push(args);
      return Promise.resolve({ request_id: "r1", status: "pending" });
    },
  });
  assertEquals(result, { request_id: "r1", status: "pending" });
  assertEquals(seen, [["u1", "https://api.example"]]);
});

Deno.test("refusals keep their code and get their status", async () => {
  for (const [code, status] of [["request_pending", 409], ["rate_limited", 429]] as const) {
    const error = await assertRejects(
      () =>
        requestExport("u1", null, {
          request: () => Promise.reject(new AppError(code, "No.")),
        }),
      AppError,
    );
    assertEquals([error.code, error.status], [code, status]);
  }
});

Deno.test("anything else is not turned into a refusal", async () => {
  await assertRejects(
    () => requestExport("u1", null, { request: () => Promise.reject(new Error("down")) }),
    Error,
    "down",
  );
});
