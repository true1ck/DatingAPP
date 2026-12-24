// The channels that are configured. A channel with a setting missing is left
// out; `mila setup` requires at least one.
//   ALERT_WEBHOOK_URL  Slack-compatible incoming webhook (the owner's own)
//   ONCALL_PHONES      comma separated, +91..., with an SMS vendor (_shared/sms.ts);
//                      MSG91 also needs MSG91_ALERT_TEMPLATE_ID
//   ONCALL_EMAILS      comma separated, sent through Resend
import { resendBaseUrl, sendViaResend } from "../_shared/resend.ts";
import { smsSender } from "../_shared/sms.ts";
import { type Env, processEnv } from "../_shared/stage.ts";
import type { Alert, Channels } from "./handler.ts";
import { alertTitle } from "./titles.ts";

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
  const sender = smsSender(env, fetchFn);
  const templateId = env("MSG91_ALERT_TEMPLATE_ID") ?? null;
  if (phones.length > 0 && sender && (templateId || !sender.needsTemplate)) {
    channels.sms = async (alert) => {
      // The kind only, so a text can never carry names.
      const message = {
        templateId,
        variables: { kind: alertTitle(alert.kind) },
        text: `Mila alert: ${alertTitle(alert.kind)}. Open the admin pages.`,
      };
      const sent = await Promise.allSettled(phones.map((phone) => sender.send(phone, message)));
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
        subject: `[${alert.severity.toUpperCase()}] Mila alert: ${alertTitle(alert.kind)}`,
        text: line(alert),
      }, fetchFn);
  }

  return channels;
}
