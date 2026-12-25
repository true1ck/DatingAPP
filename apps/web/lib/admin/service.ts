/** Service levels (`admin_service_levels`, supabase/migrations/0293_service_levels.sql). */

type Counts = {
  requests: number;
  errors: number;
  api_requests: number;
  api_under_400: number;
  slow_queries: number;
};

export type ServiceLevels = {
  hour: Counts & { p95_ms: number | null; last_report: string | null };
  month: Omit<Counts, "slow_queries"> & { since: string | null; uptime: number | null };
  days: (Counts & { day: string; worst_p95_ms: number | null; failed_minutes: number })[];
};

/** One decimal more than a whole percent, rounded down: 99.49 never reads as 99.5. */
function down(share: number): string {
  return `${(Math.floor(share * 10000 + 1e-6) / 100).toFixed(2)}%`;
}

export function uptimeWords(uptime: number | null): string {
  return uptime === null ? "Not measured" : down(uptime);
}

/** The share of requests that were quick enough: the target is 95 in 100. */
export function quickWords(c: Pick<Counts, "api_requests" | "api_under_400">): string {
  return c.api_requests === 0 ? "None yet" : down(c.api_under_400 / c.api_requests);
}

export function quickMissed(c: Pick<Counts, "api_requests" | "api_under_400">): boolean {
  return c.api_requests > 0 && c.api_under_400 * 100 < c.api_requests * 95;
}

export function errorWords(c: Pick<Counts, "requests" | "errors">): string {
  return c.requests === 0 ? "None yet" : `${c.errors} of ${c.requests}`;
}

/** Whether the host has stopped reporting: it does so every five minutes. */
export function stale(lastReport: string | null, now: Date = new Date()): boolean {
  return lastReport === null || now.getTime() - Date.parse(lastReport) > 15 * 60_000;
}
