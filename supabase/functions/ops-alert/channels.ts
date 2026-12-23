// The channels that are configured. A channel with a setting missing is left
// out; `mila setup` requires at least one.
//   ALERT_WEBHOOK_URL  Slack-compatible incoming webhook (the owner's own)
//   ONCALL_PHONES      comma separated, +91..., with the MSG91 alert template
//   ONCALL_EMAILS      comma separated, sent through Resend
import { msg91BaseUrl, sendFlowViaMsg91 } from "../_shared/msg91.ts";
import { resendBaseUrl, sendViaResend } from "../_shared/resend.ts";
import { type Env, processEnv } from "../_shared/stage.ts";
import type { Alert, Channels } from "./handler.ts";

const list = (value: string | undefined) =>
  (value ?? "").split(",").map((s) => s.trim()).filter(Boolean);

const line = (alert: Alert) =>
  `[${alert.severity.toUpperCase()}] ${alert.text} (alert ${alert.id})`;

export function channelsFromEnv(env: Env = processEnv, fetchFn: typeof fetch = fetch): Channels {
  const channels: Channels = {};

  const webhook = env("ALERT_WEBHOOK_URL");
  if (webhook) {
    channels.webhook = async (alert) => {
      const response = await fetchFn(webhook, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ text: line(alert) }),
        signal: AbortSignal.timeout(10_000),
      });
      await response.body?.cancel();
      // The URL is itself a secret: log the status only.
      if (!response.ok) throw new Error(`webhook answered ${response.status}`);
    };
  }

  const phones = list(env("ONCALL_PHONES"));
  const authKey = env("MSG91_AUTH_KEY");
  const templateId = env("MSG91_ALERT_TEMPLATE_ID");
  if (phones.length > 0 && authKey && templateId) {
    channels.sms = async (alert) => {
      const account = { authKey, templateId, baseUrl: msg91BaseUrl(env) };
      // The approved template takes the kind only, so it can never carry names.
      const sent = await Promise.allSettled(
        phones.map((phone) => sendFlowViaMsg91(account, phone, { kind: alert.kind }, fetchFn)),
      );
      const failed = sent.filter((s) => s.status === "rejected");
      if (failed.length === sent.length) throw (failed[0] as PromiseRejectedResult).reason;
    };
  }

  const emails = list(env("ONCALL_EMAILS"));
  const apiKey = env("RESEND_API_KEY");
  const from = env("EMAIL_FROM");
  if (emails.length > 0 && apiKey && from) {
    channels.email = (alert) =>
      sendViaResend({ apiKey, from, baseUrl: resendBaseUrl(env) }, {
        to: emails,
        subject: `[${alert.severity.toUpperCase()}] Mila alert: ${alert.kind}`,
        text: line(alert),
      }, fetchFn);
  }

  return channels;
}
