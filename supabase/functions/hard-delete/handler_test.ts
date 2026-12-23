import { assertEquals } from "@std/assert";
import { type EraseDeps, eraseDue } from "./handler.ts";

function fake(batches: string[][], overrides: Partial<EraseDeps> = {}) {
  const calls: string[] = [];
  const deps: EraseDeps = {
    claim: () => Promise.resolve(batches.shift() ?? []),
    removeFiles: (id) => {
      calls.push(`files ${id}`);
      return Promise.resolve();
    },
    erase: (id) => {
      calls.push(`rows ${id}`);
      return Promise.resolve();
    },
    ...overrides,
  };
  return { deps, calls };
}

Deno.test("files go before the rows, batch after batch until none are due", async () => {
  const { deps, calls } = fake([["a", "b"], ["c"]]);
  assertEquals(await eraseDue(deps), { erased: 3, failed: 0 });
  assertEquals(calls, ["files a", "rows a", "files b", "rows b", "files c", "rows c"]);
});

Deno.test("an account whose files would not go keeps its rows for the next run", async () => {
  const { deps, calls } = fake([["a", "b"]], {
    removeFiles: (id) => id === "a" ? Promise.reject(new Error("storage down")) : Promise.resolve(),
  });
  assertEquals(await eraseDue(deps), { erased: 1, failed: 1 });
  assertEquals(calls, ["rows b"]);
});
