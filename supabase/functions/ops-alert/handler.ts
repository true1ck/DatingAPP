// Delivers due operational alerts to the people on call. SQL decides what is
// due and when to repeat (claim_alerts, record_alert_send); this only sends.
// Alert text carries no names or contact details.
import { json } from "../_shared/http.ts";

export interface Alert {
  id: string;
  kind: string;
  severity: "p0" | "warn";
  text: string;
}

export interface Channels {
  webhook?: (alert: Alert) => Promise<void>;
  sms?: (alert: Alert) => Promise<void>;
  email?: (alert: Alert) => Promise<void>;
}

export interface OpsAlertDeps {
  claim(): Promise<Alert[]>;
  /** `delivered` is true if at least one channel took it. */
  record(id: string, delivered: boolean): Promise<void>;
  channels: Channels;
}

/** P0 goes everywhere. A warning costs an SMS only if there is nothing else. */
export function channelsFor(alert: Alert, channels: Channels): [string, Channels["sms"]][] {
  const configured = Object.entries(channels).filter(([, send]) => send !== undefined);
  if (alert.severity === "p0") return configured;
  const quiet = configured.filter(([name]) => name !== "sms");
  return quiet.length > 0 ? quiet : configured;
}

async function deliver(alert: Alert, channels: Channels): Promise<boolean> {
  const results = await Promise.all(
    channelsFor(alert, channels).map(async ([name, send]) => {
      try {
        await send!(alert);
        return true;
      } catch (error) {
        console.error("alert_send_failed", name, error instanceof Error ? error.message : "");
        return false;
      }
    }),
  );
  if (results.length === 0) console.error("no_alert_channel_configured");
  return results.some(Boolean);
}

export async function handleOpsAlert(deps: OpsAlertDeps): Promise<Response> {
  const alerts = await deps.claim();
  // P0 first, and one slow channel must not hold the next alert back.
  alerts.sort((a, b) => a.severity.localeCompare(b.severity));
  const delivered = await Promise.all(alerts.map(async (alert) => {
    const ok = await deliver(alert, deps.channels);
    await deps.record(alert.id, ok);
    return ok;
  }));
  return json({ claimed: alerts.length, delivered: delivered.filter(Boolean).length });
}
