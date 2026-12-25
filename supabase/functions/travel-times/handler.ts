// Fills each city's area-to-area travel times from the provider, a block at a
// time, and records how it went.

import type { Point, Provider } from "./providers.ts";

export interface Area extends Point {
  id: string;
  city_code: string;
}

export interface TravelRow {
  from: string;
  to: string;
  minutes: number;
}

export interface TravelDeps {
  provider: Provider;
  areas(): Promise<Area[]>;
  /** Writes them, leaving what the owner typed; returns how many were written. */
  save(source: string, rows: TravelRow[]): Promise<number>;
  record(source: string, saved: number, missed: number, error?: string): Promise<void>;
  wait(ms: number): Promise<void>;
}

export interface TravelResult {
  saved: number;
  missed: number;
  error?: string;
}

const chunk = <T>(items: T[], size: number) =>
  Array.from(
    { length: Math.ceil(items.length / size) },
    (_, i) => items.slice(i * size, (i + 1) * size),
  );

/** Whole minutes within what the table takes; never zero between two places. */
export const minutes = (seconds: number) => Math.min(300, Math.max(1, Math.round(seconds / 60)));

async function ask(deps: TravelDeps, from: Area[], to: Area[]) {
  try {
    return await deps.provider.matrix(from, to);
  } catch {
    // Once more, after a moment.
    await deps.wait(2000);
    return await deps.provider.matrix(from, to);
  }
}

async function city(deps: TravelDeps, areas: Area[], result: TravelResult): Promise<void> {
  const rows: TravelRow[] = [];
  const blocks = chunk(areas, deps.provider.block);
  for (const from of blocks) {
    for (const to of blocks) {
      const seconds = await ask(deps, from, to);
      from.forEach((a, i) =>
        to.forEach((b, j) => {
          if (a.id === b.id) return;
          const s = seconds[i]?.[j];
          if (s === null || s === undefined) result.missed++;
          else rows.push({ from: a.id, to: b.id, minutes: minutes(s) });
        })
      );
      // Well inside either vendor's requests a second.
      await deps.wait(200);
    }
  }
  if (rows.length > 0) result.saved += await deps.save(deps.provider.source, rows);
}

export async function importTravelTimes(deps: TravelDeps): Promise<TravelResult> {
  const result: TravelResult = { saved: 0, missed: 0 };
  try {
    const cities = new Map<string, Area[]>();
    for (const area of await deps.areas()) {
      cities.set(area.city_code, [...(cities.get(area.city_code) ?? []), area]);
    }
    for (const areas of cities.values()) await city(deps, areas, result);
    // Nothing at all came back: a key without the right to ask looks like this.
    if (result.saved === 0 && result.missed > 0) result.error = "no route was answered";
  } catch (error) {
    result.error = error instanceof Error ? error.message : "failed";
  }
  await deps.record(deps.provider.source, result.saved, result.missed, result.error);
  return result;
}
