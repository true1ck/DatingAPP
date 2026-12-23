// Delivers due notifications. SQL decides what is due (claim_push) and keeps
// the result (record_sends); this sends to the phones, and turns a message that
// must not be missed into an SMS when the push can't reach the member.
import type { PushMessage, PushOutcome } from "../_shared/fcm.ts";
import { json } from "../_shared/http.ts";

export interface PushRow {
  id: string;
  user_id: string;
  kind: string;
  channel: "push" | "sms";
  title: string;
  body: string;
  route: string;
  critical: boolean;
  collapse: string | null;
  devices: { token: string; platform: string }[];
  sms: {
    phone: string | null;
    template_id: string | null;
    variables: Record<string, string>;
  } | null;
}

export interface SendRecord {
  id: string;
  result: "done" | "retry";
  error?: string;
  /** An SMS went out in place of the push. */
  fallback?: boolean;
  dead_tokens?: string[];
}

export interface PushDeps {
  claim(limit: number): Promise<PushRow[]>;
  record(results: SendRecord[]): Promise<void>;
  /** Left out when Firebase isn't configured. */
  push?: (token: string, message: PushMessage) => Promise<PushOutcome>;
  /** Left out when the SMS provider isn't configured. */
  sms?: (
    phone: string,
    templateId: string | null,
    variables: Record<string, string>,
    text: string,
  ) => Promise<void>;
  /** False when the vendor sends plain text, so no template id is needed. */
  smsNeedsTemplate?: boolean;
  now?: () => number;
}

const BATCH = 200;
const PARALLEL = 25;
// The runtime limits the CPU a worker may use, so one run takes a bounded
// share and the schedule, every ten seconds, starts the next.
const ROWS_PER_RUN = 1000;
/** No new batch after this long, to answer within the caller's 30 seconds. */
const BUDGET_MS = 20_000;
/** Results are written this many at a time, or this soon after the first. */
const WRITE_EVERY = 25;
const WRITE_AFTER_MS = 250;

const message = (row: PushRow): PushMessage => ({
  title: row.title,
  body: row.body,
  data: { kind: row.kind, route: row.route, notification_id: row.id },
  collapse: row.collapse ?? undefined,
});

async function sendSms(row: PushRow, deps: PushDeps, reason?: string): Promise<SendRecord> {
  const done = (error: string): SendRecord => ({ id: row.id, result: "done", error });
  if (!deps.sms) return done("sms_not_configured");
  if (!row.sms?.phone) return done("no_phone");
  if (!row.sms.template_id && deps.smsNeedsTemplate !== false) return done("sms_no_template");
  const text = row.body.startsWith("Mila") ? row.body : `Mila: ${row.body}`;
  try {
    await deps.sms(row.sms.phone, row.sms.template_id, row.sms.variables, text);
  } catch (error) {
    console.error("sms_send_failed", error instanceof Error ? error.message : "");
    return { id: row.id, result: "retry", error: "sms_failed" };
  }
  return { id: row.id, result: "done", error: reason, fallback: row.channel === "push" };
}

/** `dead` collects a member's tokens that failed for good during this batch. */
export async function deliver(
  row: PushRow,
  deps: PushDeps,
  dead: Set<string>,
): Promise<SendRecord> {
  if (row.channel === "sms") return await sendSms(row, deps);

  const outcomes: PushOutcome[] = [];
  const deadNow: string[] = [];
  if (deps.push) {
    for (const { token } of row.devices) {
      if (dead.has(token)) continue;
      const outcome = await deps.push(token, message(row));
      outcomes.push(outcome);
      if (outcome === "dead") {
        dead.add(token);
        deadNow.push(token);
      }
    }
  }
  const tokens = deadNow.length > 0 ? { dead_tokens: deadNow } : {};
  // One phone is enough: sending again would buzz that one twice.
  if (outcomes.includes("sent")) return { id: row.id, result: "done", ...tokens };

  const failure = !deps.push
    ? "no_push_provider"
    : outcomes.includes("auth")
    ? "push_auth_failed"
    : outcomes.includes("retry")
    ? "push_unavailable"
    : outcomes.includes("rejected")
    ? "push_rejected"
    : "no_device";
  if (row.critical) return { ...(await sendSms(row, deps, failure)), ...tokens };
  const again = failure === "push_auth_failed" || failure === "push_unavailable";
  return { id: row.id, result: again ? "retry" : "done", error: failure, ...tokens };
}

/**
 * Records results while sending goes on, a few at a time, so that a function
 * that dies has lost at most the last few.
 */
function recorder(record: PushDeps["record"]) {
  const queue: SendRecord[] = [];
  let writing = Promise.resolve();
  let timer: ReturnType<typeof setTimeout> | undefined;
  function flush(): Promise<void> {
    clearTimeout(timer);
    timer = undefined;
    if (queue.length > 0) {
      const results = queue.splice(0);
      // If a write fails the rows stay claimed, and are tried again later.
      writing = writing.then(() => record(results)).catch((error) => {
        console.error("record_failed", error instanceof Error ? error.message : "");
      });
    }
    return writing;
  }
  return {
    add(result: SendRecord) {
      queue.push(result);
      if (queue.length >= WRITE_EVERY) flush();
      else timer ??= setTimeout(flush, WRITE_AFTER_MS);
    },
    done: flush,
  };
}

export async function handlePush(deps: PushDeps): Promise<Response> {
  const now = deps.now ?? Date.now;
  const stopAt = now() + BUDGET_MS;
  const totals = { claimed: 0, done: 0, retry: 0, sms: 0 };

  do {
    const rows = await deps.claim(BATCH);
    if (rows.length === 0) break;
    totals.claimed += rows.length;

    // One member's messages go in turn; up to 25 members at once.
    const members = new Map<string, PushRow[]>();
    for (const row of rows) {
      members.set(row.user_id, [...(members.get(row.user_id) ?? []), row]);
    }
    const queue = [...members.values()];
    const results = recorder(deps.record);
    await Promise.all(
      Array.from({ length: Math.min(PARALLEL, queue.length) }, async () => {
        for (let mine = queue.shift(); mine; mine = queue.shift()) {
          const dead = new Set<string>();
          for (const row of mine) {
            let result: SendRecord;
            try {
              result = await deliver(row, deps, dead);
            } catch (error) {
              console.error("send_failed", error instanceof Error ? error.name : "");
              result = { id: row.id, result: "retry", error: "send_failed" };
            }
            totals[result.result] += 1;
            if (result.fallback || (row.channel === "sms" && !result.error)) totals.sms += 1;
            results.add(result);
          }
        }
      }),
    );
    await results.done();
  } while (totals.claimed < ROWS_PER_RUN && now() < stopAt);
  // Counts only: no names, tokens or text.
  if (totals.claimed > 0) console.log("push_sent", JSON.stringify(totals));

  return json(totals);
}
