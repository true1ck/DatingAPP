// Travel times from Google Routes or Ola Maps, whichever has a key. Both are
// our reading of the vendors' documentation and have not been tried against the
// vendors; tools/fakes stands in for them.

import { type Env, processEnv, vendorUrl } from "../_shared/stage.ts";

export interface Point {
  lat: number;
  lng: number;
}

/** Seconds from each origin to each destination; null where there is no route. */
export interface Provider {
  source: "google" | "ola";
  /** Most origins, and most destinations, in one request. */
  block: number;
  matrix(origins: Point[], destinations: Point[]): Promise<(number | null)[][]>;
}

/** The next Saturday at noon in India, at least an hour ahead: typical weekend daytime. */
export function nextSaturdayNoon(now: Date): string {
  const at = new Date(now);
  at.setUTCHours(6, 30, 0, 0);
  at.setUTCDate(at.getUTCDate() + ((6 - at.getUTCDay() + 7) % 7));
  if (at.getTime() < now.getTime() + 3_600_000) at.setUTCDate(at.getUTCDate() + 7);
  return at.toISOString();
}

const grid = (rows: number, columns: number): (number | null)[][] =>
  Array.from({ length: rows }, () => Array<number | null>(columns).fill(null));

async function answered(response: Response, who: string): Promise<unknown> {
  if (!response.ok) {
    await response.body?.cancel();
    // The status only: an answer can repeat the address, key included.
    throw new Error(`${who} answered ${response.status}`);
  }
  return await response.json();
}

export function google(
  key: string,
  base: string,
  fetchFn: typeof fetch = fetch,
  now: () => Date = () => new Date(),
): Provider {
  const waypoint = (p: Point) => ({
    waypoint: { location: { latLng: { latitude: p.lat, longitude: p.lng } } },
  });
  return {
    source: "google",
    // 625 elements a request with traffic.
    block: 25,
    async matrix(origins, destinations) {
      const response = await fetchFn(`${base}/distanceMatrix/v2:computeRouteMatrix`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-goog-api-key": key,
          "x-goog-fieldmask": "originIndex,destinationIndex,duration,condition",
        },
        body: JSON.stringify({
          origins: origins.map(waypoint),
          destinations: destinations.map(waypoint),
          travelMode: "DRIVE",
          routingPreference: "TRAFFIC_AWARE",
          departureTime: nextSaturdayNoon(now()),
        }),
        signal: AbortSignal.timeout(20_000),
      });
      const elements = await answered(response, "google routes") as {
        originIndex?: number;
        destinationIndex?: number;
        duration?: string;
        condition?: string;
      }[];
      const seconds = grid(origins.length, destinations.length);
      for (const e of elements) {
        // A zero index may be left out of the answer.
        const row = seconds[e.originIndex ?? 0];
        const value = /^(\d+(?:\.\d+)?)s$/.exec(e.duration ?? "")?.[1];
        if (row && value && e.condition === "ROUTE_EXISTS") {
          row[e.destinationIndex ?? 0] = Number(value);
        }
      }
      return seconds;
    },
  };
}

export function ola(key: string, base: string, fetchFn: typeof fetch = fetch): Provider {
  const list = (points: Point[]) => points.map((p) => `${p.lat},${p.lng}`).join("|");
  return {
    source: "ola",
    block: 10,
    async matrix(origins, destinations) {
      const query = new URLSearchParams({
        origins: list(origins),
        destinations: list(destinations),
        mode: "driving",
        api_key: key,
      });
      const response = await fetchFn(`${base}/routing/v1/distanceMatrix?${query}`, {
        signal: AbortSignal.timeout(20_000),
      });
      const body = await answered(response, "ola maps") as {
        rows?: { elements?: { status?: string; duration?: number }[] }[];
      };
      return grid(origins.length, destinations.length).map((row, i) =>
        row.map((_, j) => {
          const element = body.rows?.[i]?.elements?.[j];
          return element?.status === "OK" && typeof element.duration === "number"
            ? element.duration
            : null;
        })
      );
    },
  };
}

/** Google when it has a key, else Ola; null with neither. */
export function providerFrom(
  env: Env = processEnv,
  fetchFn: typeof fetch = fetch,
): Provider | null {
  const googleKey = env("GOOGLE_ROUTES_API_KEY");
  if (googleKey) {
    const base = vendorUrl(
      "maps",
      "GOOGLE_ROUTES_BASE_URL",
      "https://routes.googleapis.com",
      env,
    );
    return google(googleKey, base, fetchFn);
  }
  const olaKey = env("OLA_MAPS_API_KEY");
  if (olaKey) {
    return ola(
      olaKey,
      vendorUrl("maps", "OLA_MAPS_BASE_URL", "https://api.olamaps.io", env),
      fetchFn,
    );
  }
  return null;
}
