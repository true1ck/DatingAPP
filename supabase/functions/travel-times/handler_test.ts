import { assertEquals, assertThrows } from "@std/assert";
import {
  type Area,
  importTravelTimes,
  minutes,
  type TravelDeps,
  type TravelRow,
} from "./handler.ts";
import { google, nextSaturdayNoon, ola, type Provider, providerFrom } from "./providers.ts";

const area = (id: string, city: string): Area => ({ id, city_code: city, lat: 12.9, lng: 77.6 });
const areas = [area("a", "blr"), area("b", "blr"), area("c", "blr"), area("p", "pnq")];

function deps(provider: Provider) {
  const saved: TravelRow[] = [];
  const records: unknown[][] = [];
  const value: TravelDeps = {
    provider,
    areas: () => Promise.resolve(areas),
    save: (_, rows) => {
      saved.push(...rows);
      return Promise.resolve(rows.length);
    },
    record: (...args) => {
      records.push(args);
      return Promise.resolve();
    },
    wait: () => Promise.resolve(),
  };
  return { value, saved, records };
}

const fixed = (seconds: number | null, calls: [number, number][] = []): Provider => ({
  source: "google",
  block: 2,
  matrix: (from, to) => {
    calls.push([from.length, to.length]);
    return Promise.resolve(from.map(() => to.map(() => seconds)));
  },
});

Deno.test("every pair of a city's areas is asked in blocks, and none across cities", async () => {
  const calls: [number, number][] = [];
  const d = deps(fixed(905, calls));
  const result = await importTravelTimes(d.value);
  assertEquals(calls, [[2, 2], [2, 1], [1, 2], [1, 1], [1, 1]]);
  assertEquals(result, { saved: 6, missed: 0 });
  assertEquals(d.saved.map((r) => `${r.from}${r.to}`).sort(), ["ab", "ac", "ba", "bc", "ca", "cb"]);
  assertEquals(d.saved[0].minutes, 15);
  assertEquals(d.records, [["google", 6, 0, undefined]]);
});

Deno.test("minutes stay within the table", () => {
  assertEquals(minutes(5), 1);
  assertEquals(minutes(905), 15);
  assertEquals(minutes(90_000), 300);
});

Deno.test("a pair without a route is counted, and nothing at all is a failure", async () => {
  const d = deps(fixed(null));
  const result = await importTravelTimes(d.value);
  assertEquals(result, { saved: 0, missed: 6, error: "no route was answered" });
  assertEquals(d.records, [["google", 0, 6, "no route was answered"]]);
});

Deno.test("a failed request is tried once more, then recorded", async () => {
  let tries = 0;
  const flaky: Provider = {
    source: "ola",
    block: 10,
    matrix: (from, to) => {
      tries++;
      if (tries === 1) return Promise.reject(new Error("ola maps answered 500"));
      return Promise.resolve(from.map(() => to.map(() => 600)));
    },
  };
  assertEquals((await importTravelTimes(deps(flaky).value)).saved, 6);

  const down: Provider = {
    ...flaky,
    matrix: () => Promise.reject(new Error("ola maps answered 403")),
  };
  const d = deps(down);
  assertEquals((await importTravelTimes(d.value)).error, "ola maps answered 403");
  assertEquals(d.records, [["ola", 0, 0, "ola maps answered 403"]]);
});

Deno.test("Google is asked with the key in a header, for a Saturday noon", async () => {
  let asked: { url: string; init: RequestInit } | undefined;
  const fetchFn: typeof fetch = (url, init) => {
    asked = { url: String(url), init: init! };
    return Promise.resolve(Response.json([
      { destinationIndex: 1, duration: "600s", condition: "ROUTE_EXISTS" },
      { originIndex: 1, duration: "120s", condition: "ROUTE_EXISTS" },
      { originIndex: 1, destinationIndex: 1, condition: "ROUTE_NOT_FOUND" },
    ]));
  };
  const provider = google(
    "key-1",
    "https://routes.example.test",
    fetchFn,
    () => new Date("2030-01-05T09:00:00Z"),
  );
  const got = await provider.matrix(areas.slice(0, 2), areas.slice(0, 2));
  assertEquals(got, [[null, 600], [120, null]]);
  assertEquals(asked!.url, "https://routes.example.test/distanceMatrix/v2:computeRouteMatrix");
  assertEquals((asked!.init.headers as Record<string, string>)["x-goog-api-key"], "key-1");
  const body = JSON.parse(String(asked!.init.body));
  assertEquals(body.departureTime, "2030-01-12T06:30:00.000Z");
  assertEquals(body.origins.length, 2);
});

Deno.test("Saturday noon is at least an hour ahead", () => {
  assertEquals(nextSaturdayNoon(new Date("2030-01-03T00:00:00Z")), "2030-01-05T06:30:00.000Z");
  assertEquals(nextSaturdayNoon(new Date("2030-01-05T05:00:00Z")), "2030-01-05T06:30:00.000Z");
  assertEquals(nextSaturdayNoon(new Date("2030-01-05T06:00:00Z")), "2030-01-12T06:30:00.000Z");
});

Deno.test("Ola's rows are read, and a failure says only the status", async () => {
  let url = "";
  const fetchFn: typeof fetch = (u) => {
    url = String(u);
    return Promise.resolve(Response.json({
      status: "SUCCESS",
      rows: [{ elements: [{ status: "OK", duration: 0 }, { status: "OK", duration: 300 }] }],
    }));
  };
  const got = await ola("k", "https://api.example.test", fetchFn).matrix(
    areas.slice(0, 1),
    areas.slice(0, 2),
  );
  assertEquals(got, [[0, 300]]);
  assertEquals(new URL(url).searchParams.get("origins"), "12.9,77.6");

  const refused: typeof fetch = () => Promise.resolve(new Response("bad key k", { status: 401 }));
  await ola("k", "https://api.example.test", refused).matrix(areas, areas).then(
    () => {
      throw new Error("should fail");
    },
    (error) => assertEquals((error as Error).message, "ola maps answered 401"),
  );
});

Deno.test("Google when it has a key, else Ola, else nothing; no stand-in in production", () => {
  const env = (v: Record<string, string>) => (n: string) => v[n];
  assertEquals(
    providerFrom(env({ GOOGLE_ROUTES_API_KEY: "g", OLA_MAPS_API_KEY: "o" }))?.source,
    "google",
  );
  assertEquals(providerFrom(env({ OLA_MAPS_API_KEY: "o" }))?.source, "ola");
  assertEquals(providerFrom(env({})), null);
  assertThrows(() =>
    providerFrom(env({ OLA_MAPS_API_KEY: "o", OLA_MAPS_BASE_URL: "http://fakes:8200/ola" }))
  );
});
