import { assertEquals } from "@std/assert";
import { type Change, handleMemberAccess, type MemberAccessDeps } from "./handler.ts";

function fake(changes: Change[], failFor = "") {
  const calls: string[] = [];
  const deps: MemberAccessDeps = {
    claim: () => Promise.resolve(changes),
    setBanned(userId, banned) {
      if (userId === failFor) return Promise.reject(new Error("auth is down"));
      calls.push(`auth ${userId} ${banned}`);
      return Promise.resolve();
    },
    hashPhone: (phone) => Promise.resolve(`hash(${phone})`),
    eraseUnderage(userId) {
      calls.push(`erase ${userId}`);
      return Promise.resolve();
    },
    record(id, ok, hash, error) {
      calls.push(`record ${id} ${ok} ${hash} ${error}`);
      return Promise.resolve();
    },
  };
  return { deps, calls };
}

const change = (id: string, user: string, action: Change["action"], phone: string | null) => ({
  id,
  user_id: user,
  action,
  phone,
});

Deno.test("a ban reaches Auth before the number is recorded", async () => {
  const { deps, calls } = fake([change("1", "u1", "ban", "+919876543210")]);
  const response = await handleMemberAccess(deps);
  assertEquals(await response.json(), { claimed: 1, done: 1 });
  assertEquals(calls, ["auth u1 true", "record 1 true hash(+919876543210) null"]);
});

Deno.test("one failure is recorded and does not stop the rest", async () => {
  const { deps, calls } = fake(
    [change("1", "u1", "ban", "+919876543210"), change("2", "u2", "unban", null)],
    "u1",
  );
  const response = await handleMemberAccess(deps);
  assertEquals(await response.json(), { claimed: 2, done: 1 });
  assertEquals(calls, [
    "record 1 false null auth is down",
    "auth u2 false",
    "record 2 true null null",
  ]);
});

Deno.test("an under-age finding erases the account and is not a ban", async () => {
  const { deps, calls } = fake([change("3", "u3", "erase_underage", "+919876543210")]);
  await (await handleMemberAccess(deps)).body?.cancel();
  assertEquals(calls, ["erase u3", "record 3 true null null"]);
});
