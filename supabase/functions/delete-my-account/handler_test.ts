import { assertEquals, assertRejects } from "@std/assert";
import { AppError } from "../_shared/http.ts";
import { deleteAccount, type DeleteDeps } from "./handler.ts";

function fake(overrides: Partial<DeleteDeps> = {}) {
  const calls: string[] = [];
  const deps: DeleteDeps = {
    remove: (userId, evenWithDate) => {
      calls.push(`remove ${userId} ${evenWithDate}`);
      return Promise.resolve({ hard_delete_on: "2027-01-22" });
    },
    signOutEverywhere: () => {
      calls.push("sign out");
      return Promise.resolve();
    },
    ...overrides,
  };
  return { deps, calls };
}

Deno.test("nothing happens without the typed word", async () => {
  const { deps, calls } = fake();
  for (const body of [{}, { confirm: "delete" }, { confirm: true }]) {
    await assertRejects(() => deleteAccount("u1", body, deps), AppError);
  }
  assertEquals(calls, []);
});

Deno.test("closes the account and then ends every session", async () => {
  const { deps, calls } = fake();
  assertEquals(await deleteAccount("u1", { confirm: "DELETE" }, deps), {
    hard_delete_on: "2027-01-22",
  });
  assertEquals(calls, ["remove u1 false", "sign out"]);
});

Deno.test("only a true yes goes past a booked date", async () => {
  const { deps, calls } = fake();
  await deleteAccount("u1", { confirm: "DELETE", even_with_date: "yes" }, deps);
  await deleteAccount("u1", { confirm: "DELETE", even_with_date: true }, deps);
  assertEquals(calls.filter((c) => c.startsWith("remove")), ["remove u1 false", "remove u1 true"]);
});

Deno.test("a booked date is a 409 and sessions stay", async () => {
  const { deps, calls } = fake({
    remove: () => Promise.reject(new AppError("active_date_soon", "You have a date booked.")),
  });
  const error = await assertRejects(
    () => deleteAccount("u1", { confirm: "DELETE" }, deps),
    AppError,
  );
  assertEquals([error.code, error.status], ["active_date_soon", 409]);
  assertEquals(calls, []);
});

Deno.test("a failed sign-out does not hide that the account was closed", async () => {
  const { deps } = fake({ signOutEverywhere: () => Promise.reject(new Error("auth down")) });
  assertEquals(
    (await deleteAccount("u1", { confirm: "DELETE" }, deps)).hard_delete_on,
    "2027-01-22",
  );
});
