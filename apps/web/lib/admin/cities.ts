/** A city by its name, from the rows of `public.cities`; the code only if unknown. */
export type CityRow = { code: string; name: string };

export function cityName(cities: readonly CityRow[], code: string | null | undefined): string {
  if (!code) return "";
  return cities.find((c) => c.code === code)?.name ?? code.toUpperCase();
}
