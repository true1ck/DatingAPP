// POST /functions/v1/travel-times, by the monthly schedule or `mila
// travel-times`. It answers at once: a city takes longer than the caller waits.
import { requireCron } from "../_shared/cron.ts";
import { fromPostgres, serviceClient } from "../_shared/db.ts";
import { endpoint, json } from "../_shared/http.ts";
import { reportError } from "../_shared/report.ts";
import { type Area, importTravelTimes } from "./handler.ts";
import { providerFrom } from "./providers.ts";

declare const EdgeRuntime: { waitUntil(work: Promise<unknown>): void };

const db = serviceClient();

async function rpc<T>(name: string, args: Record<string, unknown> = {}): Promise<T> {
  const { data, error } = await db.rpc(name, args);
  if (error) throw fromPostgres(error);
  return data as T;
}

Deno.serve(endpoint(async (req) => {
  await requireCron(req, "travel-times");
  const provider = providerFrom();
  if (!provider) return json({ skipped: "no_key" });
  EdgeRuntime.waitUntil(
    importTravelTimes({
      provider,
      areas: () => rpc<Area[]>("travel_areas"),
      save: (source, rows) => rpc("save_travel_minutes", { p_source: source, p_rows: rows }),
      record: (source, saved, missed, error) =>
        rpc("record_travel_import", {
          p_source: source,
          p_saved: saved,
          p_missed: missed,
          p_error: error ?? null,
        }),
      wait: (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
    }).then((result) => {
      console.log("travel_times", result.saved, result.missed, result.error ?? "");
      if (result.error) reportError(new Error(result.error), "travel-times");
    }).catch((error) => {
      console.error("travel_times_failed", error instanceof Error ? error.message : "");
      reportError(error, "travel-times");
    }),
  );
  return json({ started: provider.source }, 202);
}));
