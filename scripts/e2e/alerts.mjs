// An operational alert from the database to the stand-in webhook, SMS and email:
// delivered by the schedule, repeated, and quiet once acknowledged. Needs the
// Vault secrets the database calls functions with. Run by matching.mjs.
import { check, psql, received, sleep, startFakes } from "./lib.mjs";

async function until(read, seconds) {
  for (let attempt = 0; attempt < seconds * 2; attempt++) {
    const value = await read();
    if (value) return value;
    await sleep(500);
  }
  return null;
}

export async function checkAlerts({ call, staffToken }) {
  await startFakes();
  const key = `e2e:${Date.now()}`;
  const alert = () =>
    JSON.parse(psql(`select to_json(a) from public.ops_alerts a where dedupe_key = '${key}'`));
  // What this alert caused, by channel. A text carries its kind; a mail says the
  // kind in words, so it is known by the alert's own line.
  const messages = async (channel) =>
    (await received(channel)).filter((m) =>
      JSON.stringify(m).includes(channel === "email" ? `E2E ${key}` : "e2e_check"));
  const webhooks = async () =>
    (await received("webhook")).filter((m) => m.body.text?.includes(`E2E ${key}`));

  try {
    psql(`select public.raise_alert('e2e_check', 'p0', '${key}', 'E2E ${key}', '{}')`);

    const refused = await call("/functions/v1/ops-alert");
    check("only the schedule can send alerts", refused.status === 401, refused.body);

    // Nothing here calls the function: pg_cron does, within a minute.
    const first = await until(async () => alert().sent_count === 1, 90);
    check("a due alert is sent by the schedule", first, alert());
    const [hook] = await webhooks();
    check("it reaches the webhook", hook?.body.text.startsWith("[P0] "), hook);
    const sms = await messages("sms");
    check("the on-call phone gets the template with no free text",
      sms.length === 1 && sms[0].to === "+910000000009" &&
        JSON.stringify(sms[0].variables) === '{"kind":"e2e_check"}', sms);
    const mail = await messages("email");
    check("and the on-call inbox gets mail, under a subject in words",
      mail.length === 1 && mail[0].to[0] === "oncall@example.test" &&
        mail[0].subject === "[P0] Mila alert: e2e check", mail);

    psql("select public.invoke_edge_function('ops-alert')");
    await sleep(3000);
    check("it is not sent again at once", (await webhooks()).length === 1, await webhooks());

    const due = () =>
      psql(`update public.ops_alerts set next_send_at = now() where dedupe_key = '${key}';
            select public.invoke_edge_function('ops-alert')`);
    due();
    await until(async () => alert().sent_count === 2, 30);
    check("an unacknowledged P0 repeats",
      alert().sent_count === 2 && (await webhooks()).length === 2, alert());

    const acknowledge = () =>
      call("/rest/v1/rpc/admin_ack_alert", { token: staffToken, body: { alert_id: alert().id } });
    // The caller signs in as a reviewer: only the owner or safety may quiet a P0.
    const early = await acknowledge();
    check("a reviewer cannot quiet a P0", early.body?.message === "not_allowed" && !alert().acked_at,
      early.body);
    const staffId = JSON.parse(Buffer.from(staffToken.split(".")[1], "base64url")).sub;
    psql(`insert into public.staff_roles (user_id, role) values ('${staffId}', 'safety')`);

    const ack = await acknowledge();
    check("safety staff can acknowledge it", ack.status === 204, ack.body);
    due();
    await sleep(3000);
    check("and then it stops",
      alert().sent_count === 2 && (await webhooks()).length === 2, alert());
  } finally {
    psql(`delete from public.ops_alerts where dedupe_key = '${key}'`);
  }
}
