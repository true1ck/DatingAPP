import { assertEquals, assertRejects } from "@std/assert";
import { AppError } from "../_shared/http.ts";
import { download, type DownloadDeps } from "./handler.ts";

const id = "0b9f2f1a-6a3d-4f3e-9a30-1f6a6b1f0c11";

function deps(overrides: Partial<DownloadDeps> = {}) {
  const signed: [string, number][] = [];
  const all: DownloadDeps = {
    file: (userId, requestId) => Promise.resolve(`${userId}/${requestId}.json`),
    sign: (path, seconds) => {
      signed.push([path, seconds]);
      return Promise.resolve("http://kong:8000/storage/v1/object/sign/exports/a.json?token=t");
    },
    ...overrides,
  };
  return { all, signed };
}

Deno.test("signs the member's own file for ten minutes, on the public address", async () => {
  const { all, signed } = deps();
  const result = await download("u1", { request_id: id }, "https://api.example", all);
  assertEquals(result.url, "https://api.example/storage/v1/object/sign/exports/a.json?token=t");
  assertEquals(signed, [[`u1/${id}.json`, 600]]);
});

Deno.test("refuses a request id that isn't one, before asking the database", async () => {
  const { all, signed } = deps();
  await assertRejects(() => download("u1", { request_id: "../x" }, null, all), AppError);
  await assertRejects(() => download("u1", {}, null, all), AppError);
  assertEquals(signed, []);
});

Deno.test("someone else's copy and an expired one are refused with their status", async () => {
  for (const [code, status] of [["not_found", 404], ["not_ready", 409]] as const) {
    const { all, signed } = deps({ file: () => Promise.reject(new AppError(code, "No.")) });
    const error = await assertRejects(
      () => download("u1", { request_id: id }, null, all),
      AppError,
    );
    assertEquals([error.code, error.status], [code, status]);
    assertEquals(signed, []);
  }
});
