import { assertEquals, assertRejects } from "@std/assert";
import type { SupabaseClient } from "@supabase/supabase-js";
import { eraseUnderage } from "./underage.ts";

/** A database and sign-in service that note what was done to an account. */
function fake(answers: { erasable?: boolean; erased?: boolean; failing?: string } = {}) {
  const calls: string[] = [];
  const done = (name: string, data: unknown) => {
    calls.push(name);
    const error = answers.failing === name ? { message: `${name} failed` } : null;
    return Promise.resolve({ data: error ? null : data, error });
  };
  const db = {
    from: () => ({
      select: () => ({
        eq: () => ({
          maybeSingle: () =>
            Promise.resolve({ data: { phone_e164: "+919800000001" }, error: null }),
        }),
      }),
    }),
    rpc: (name: string) =>
      done(name, name === "record_underage" ? answers.erasable ?? true : answers.erased ?? true),
    storage: {
      from: (bucket: string) => ({ list: () => done(`files:${bucket}`, []) }),
    },
    auth: {
      admin: {
        updateUserById: () => done("ban", {}),
        deleteUser: () => done("delete", {}),
      },
    },
  };
  Deno.env.set("PHONE_HASH_SECRET", "a test secret");
  return { db: db as unknown as SupabaseClient, calls };
}

Deno.test("closed, then files, then the same erasure as any account's", async () => {
  const t = fake();
  await eraseUnderage(t.db, "u1");
  assertEquals(t.calls[0], "record_underage");
  assertEquals(t.calls.at(-1), "erase_member");
  assertEquals(t.calls.filter((c) => c.startsWith("files:")).length, 4);
  assertEquals(t.calls.includes("delete"), false);
});

Deno.test("while a safety case holds it, nothing of the account is removed", async () => {
  const t = fake({ erasable: false });
  await eraseUnderage(t.db, "u1");
  assertEquals(t.calls, ["record_underage", "ban"]);
});

Deno.test("a sign-in without a profile is removed, and a failure is not passed over", async () => {
  const t = fake({ erased: false });
  await eraseUnderage(t.db, "u1");
  assertEquals(t.calls.at(-1), "delete");
  for (const failing of ["record_underage", "erase_member"]) {
    await assertRejects(() => eraseUnderage(fake({ failing }).db, "u1"));
  }
});
