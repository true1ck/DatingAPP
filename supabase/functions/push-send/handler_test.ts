import { assert, assertEquals } from "@std/assert";
import type { PushOutcome } from "../_shared/fcm.ts";
import { handlePush, type PushDeps, type PushRow, type SendRecord } from "./handler.ts";
import { pushFromEnv, smsFromEnv } from "./providers.ts";

let serial = 0;
function row(over: Partial<PushRow> = {}): PushRow {
  serial += 1;
  return {
    id: `n${serial}`,
    user_id: `u${serial}`,
    kind: "weekly_drop",
    channel: "push",
    title: "Title",
    body: "Body",
    route: "/intros",
    critical: false,
    collapse: null,
    devices: [{ token: `d${serial}`, platform: "android" }],
    sms: null,
    ...over,
  };
}

const critical = (over: Partial<PushRow> = {}) =>
  row({
    kind: "date_cancelled",
    critical: true,
    sms: { phone: "+919900000001", template_id: "tpl", variables: { time: "8 PM" } },
    ...over,
  });

/** `answer` says what FCM does with a token. */
function fake(
  batches: PushRow[][],
  answer: (token: string) => PushOutcome = () => "sent",
  over: Partial<PushDeps> = {},
) {
  const pushed: string[] = [];
  const texts: [string, string | null, Record<string, string>][] = [];
  const records: SendRecord[] = [];
  const deps: PushDeps = {
    claim: () => Promise.resolve(batches.shift() ?? []),
    record: (results) => {
      records.push(...results);
      return Promise.resolve();
    },
    push: (token) => {
      pushed.push(token);
      return Promise.resolve(answer(token));
    },
    sms: (phone, template, variables) => {
      texts.push([phone, template, variables]);
      return Promise.resolve();
    },
    ...over,
  };
  const run = async () => {
    const totals = await (await handlePush(deps)).json();
    return { totals, by: new Map(records.map((r) => [r.id, r])) };
  };
  return { run, pushed, texts, records };
}

Deno.test("pushes each row once, batch after batch, until none is due", async () => {
  const rows = [row(), row(), row()];
  const t = fake([rows.slice(0, 2), rows.slice(2)]);
  const { totals, by } = await t.run();
  assertEquals(totals, { claimed: 3, done: 3, retry: 0, sms: 0 });
  assertEquals(t.pushed.length, 3);
  for (const r of rows) assertEquals(by.get(r.id), { id: r.id, result: "done" });
});

Deno.test("the message carries the kind, route and id", async () => {
  let seen: unknown;
  const r = row({ collapse: "chat:1" });
  await fake([[r]], () => "sent", {
    push: (_token, message) => {
      seen = message;
      return Promise.resolve("sent");
    },
  }).run();
  assertEquals(seen, {
    title: "Title",
    body: "Body",
    data: { kind: "weekly_drop", route: "/intros", notification_id: r.id },
    collapse: "chat:1",
  });
});

Deno.test("a member's dead token is removed and not tried again", async () => {
  const devices = [{ token: "old", platform: "android" }, { token: "new", platform: "ios" }];
  const rows = [row({ user_id: "u", devices }), row({ user_id: "u", devices })];
  const t = fake([rows], (token) => token === "old" ? "dead" : "sent");
  const { by } = await t.run();
  assertEquals(t.pushed, ["old", "new", "new"]);
  assertEquals(by.get(rows[0].id), { id: rows[0].id, result: "done", dead_tokens: ["old"] });
  assertEquals(by.get(rows[1].id), { id: rows[1].id, result: "done" });
});

Deno.test("what couldn't be sent waits, or stays in the list", async () => {
  const busy = row({ devices: [{ token: "busy", platform: "ios" }] });
  const locked = row({ devices: [{ token: "locked", platform: "ios" }] });
  const odd = row({ devices: [{ token: "odd", platform: "ios" }] });
  const gone = row({ devices: [{ token: "gone", platform: "ios" }] });
  const none = row({ devices: [] });
  const answers: Record<string, PushOutcome> = {
    busy: "retry",
    locked: "auth",
    odd: "rejected",
    gone: "dead",
  };
  const t = fake([[busy, locked, odd, gone, none]], (token) => answers[token]);
  const { by, totals } = await t.run();
  assertEquals(
    [busy, locked, odd, gone, none].map((r) => [by.get(r.id)!.result, by.get(r.id)!.error]),
    [
      ["retry", "push_unavailable"],
      ["retry", "push_auth_failed"],
      ["done", "push_rejected"],
      ["done", "no_device"],
      ["done", "no_device"],
    ],
  );
  assertEquals(totals.sms, 0);
  assertEquals(t.texts.length, 0);
});

Deno.test("what must not be missed goes by SMS when the push can't get through", async () => {
  const none = critical({ devices: [] });
  const failed = critical();
  const reached = critical();
  const t = fake(
    [[none, failed, reached]],
    (token) => token === failed.devices[0].token ? "retry" : "sent",
  );
  const { by, totals } = await t.run();
  assertEquals(by.get(none.id), {
    id: none.id,
    result: "done",
    error: "no_device",
    fallback: true,
  });
  assertEquals(by.get(failed.id), {
    id: failed.id,
    result: "done",
    error: "push_unavailable",
    fallback: true,
  });
  assertEquals(by.get(reached.id), { id: reached.id, result: "done" });
  assertEquals(totals.sms, 2);
  assertEquals(t.texts[0], ["+919900000001", "tpl", { time: "8 PM" }]);
});

Deno.test("without Firebase the list keeps everything and only critical rows are texted", async () => {
  const plain = row();
  const must = critical();
  const t = fake([[plain, must]], () => "sent", { push: undefined });
  const { by } = await t.run();
  assertEquals(by.get(plain.id), { id: plain.id, result: "done", error: "no_push_provider" });
  assertEquals(by.get(must.id)!.fallback, true);
  assertEquals(t.texts.length, 1);
});

Deno.test("says why an SMS could not go, and retries one that failed", async () => {
  const noTemplate = critical({
    devices: [],
    sms: { phone: "+91", template_id: null, variables: {} },
  });
  const noPhone = critical({
    devices: [],
    sms: { phone: null, template_id: "t", variables: {} },
  });
  // A vendor that sends plain text needs no registered template.
  const plain = critical({
    devices: [],
    body: "Your date is off.",
    sms: { phone: "+919900000002", template_id: null, variables: {} },
  });
  const sent: unknown[] = [];
  await fake([[plain]], () => "sent", {
    smsNeedsTemplate: false,
    sms: (phone, template, _variables, text) => {
      sent.push([phone, template, text]);
      return Promise.resolve();
    },
  }).run();
  assertEquals(sent, [["+919900000002", null, "Mila: Your date is off."]]);
  const t = fake([[noTemplate, noPhone]]);
  const { by } = await t.run();
  assertEquals(by.get(noTemplate.id)!.error, "sms_no_template");
  assertEquals(by.get(noPhone.id)!.error, "no_phone");

  const unset = critical({ devices: [] });
  const off = await fake([[unset]], () => "sent", { sms: undefined }).run();
  assertEquals(off.by.get(unset.id)!.error, "sms_not_configured");

  const down = critical({ devices: [] });
  const failing = await fake([[down]], () => "sent", {
    sms: () => Promise.reject(new Error("msg91 send failed: 500")),
  }).run();
  assertEquals(failing.by.get(down.id), { id: down.id, result: "retry", error: "sms_failed" });
});

Deno.test("a row made for SMS is only texted", async () => {
  const r = critical({ channel: "sms" });
  const t = fake([[r]]);
  const { by, totals } = await t.run();
  assertEquals(t.pushed.length, 0);
  assertEquals(by.get(r.id), { id: r.id, result: "done", error: undefined, fallback: false });
  assertEquals(totals.sms, 1);
});

Deno.test("at most 25 members are sent to at once", async () => {
  let running = 0;
  let most = 0;
  const t = fake([Array.from({ length: 200 }, () => row())], () => "sent", {
    push: async () => {
      most = Math.max(most, ++running);
      await new Promise((resolve) => setTimeout(resolve, 1));
      running -= 1;
      return "sent";
    },
  });
  const { totals } = await t.run();
  assertEquals([totals.done, most], [200, 25]);
});

Deno.test("results are written while sending goes on", async () => {
  // As if the function were killed late: all but the last few are recorded.
  const writes: [number, number][] = [];
  let pushes = 0;
  const rows = Array.from({ length: 60 }, () => row({ user_id: "one" }));
  await fake([rows], () => "sent", {
    push: async () => {
      pushes += 1;
      await new Promise((resolve) => setTimeout(resolve, 1));
      return "sent";
    },
    record: (results) => {
      writes.push([pushes, results.length]);
      return Promise.resolve();
    },
  }).run();
  assertEquals(writes.map(([, n]) => n), [25, 25, 10]);
  assert(writes[0][0] <= 26, `first write after ${writes[0][0]} pushes`);
});

Deno.test("a slow trickle is written without waiting for 25", async () => {
  const writes: number[] = [];
  const rows = Array.from({ length: 2 }, () => row({ user_id: "one" }));
  await fake([rows], () => "sent", {
    push: async (token) => {
      await new Promise((resolve) =>
        setTimeout(resolve, token === rows[1].devices[0].token ? 400 : 1)
      );
      return "sent";
    },
    record: (results) => {
      writes.push(results.length);
      return Promise.resolve();
    },
  }).run();
  assertEquals(writes, [1, 1]);
});

Deno.test("one run takes at most a thousand rows", async () => {
  const batches = Array.from({ length: 7 }, () => Array.from({ length: 200 }, () => row()));
  const { totals } = await fake(batches).run();
  assertEquals([totals.claimed, batches.length], [1000, 2]);
});

Deno.test("a lost write doesn't stop the rest", async () => {
  let calls = 0;
  const t = fake([[row(), row()]], () => "sent", {
    record: () => ++calls === 1 ? Promise.reject(new Error("down")) : Promise.resolve(),
  });
  const { totals } = await t.run();
  assertEquals(totals.done, 2);
});

Deno.test("no new batch is started after twenty seconds", async () => {
  let clock = 0;
  const batches = [[row()], [row()], [row()]];
  // Each batch takes twelve seconds: the third would start at twenty-four.
  const t = fake(batches, () => "sent", { now: () => (clock += 12_000) });
  const { totals } = await t.run();
  assertEquals([totals.claimed, batches.length], [2, 1]);
});

Deno.test("only what is configured is used", () => {
  const env = (values: Record<string, string>) => (name: string) => values[name];
  assertEquals(pushFromEnv(env({})), undefined);
  assertEquals(smsFromEnv(env({})), undefined);
  assert(smsFromEnv(env({ MSG91_AUTH_KEY: "k" })));
});

Deno.test("a service account that can't be used reports an auth fault", async () => {
  const push = pushFromEnv((name) => name === "FCM_SERVICE_ACCOUNT" ? "{}" : undefined)!;
  assertEquals(await push("d", { title: "t", body: "b", data: {} }), "auth");
});
