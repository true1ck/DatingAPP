/** A city by its name, from the rows of `public.cities`; the code only if unknown. */
export type CityRow = { code: string; name: string };

export function cityName(cities: readonly CityRow[], code: string | null | undefined): string {
  if (!code) return "";
  return cities.find((c) => c.code === code)?.name ?? code.toUpperCase();
}

/** What `admin_city_pool` counts: who could be introduced today. */
export type CityPool = {
  name: string;
  weekly_matching_open: boolean;
  women: number;
  men: number;
  nonbinary: number;
};

/** Weekly matching is meant to start at about this many women, and as many men. */
export const POOL_GATE = 150;

/** Said before weekly introductions are switched on for a city. */
export function poolWarning(pool: CityPool): string {
  const n = (count: number, one: string, many: string) => `${count} ${count === 1 ? one : many}`;
  const ready = [
    n(pool.women, "woman", "women"),
    n(pool.men, "man", "men"),
    ...(pool.nonbinary > 0 ? [n(pool.nonbinary, "nonbinary member", "nonbinary members")] : []),
  ];
  const list = `${ready.slice(0, -1).join(", ")} and ${ready.at(-1)}`;
  const gate = `Weekly introductions are meant to start at about ${POOL_GATE} women and ${POOL_GATE} men`;
  const short = pool.women < POOL_GATE || pool.men < POOL_GATE;
  return `${pool.name} has ${list} ready to be introduced. ${
    short
      ? `${gate}: with fewer, matches are weak and weeks come up empty. Until then, introduce people by hand or through events.`
      : `${gate}, and it has them.`
  }`;
}
