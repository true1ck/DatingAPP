import type { Metadata } from "next";
import Link from "next/link";
import { button, textLink } from "@/components/button";
import { Figures } from "@/components/figures";
import { Empty, ErrorNotice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { LOW_SUPPLY, supplyByCity, venueError } from "@/lib/admin/venues";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { ownerOnly } from "@/lib/roles";
import type { AdminPartner } from "@/lib/rpc/partners";
import type { AdminVenue } from "@/lib/rpc/venues";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = { title: "Venues" };

export default async function VenuesPage({ searchParams }: PageProps<"/admin/venues">) {
  await requireStaff(ownerOnly);
  const { error: code } = await searchParams;
  const supabase = await createClient();
  const [listed, cities, partners] = await Promise.all([
    supabase.rpc("admin_venues"),
    supabase.from("cities").select("code, name, weekly_matching_open").order("code"),
    supabase.rpc("admin_partners"),
  ]);
  if (listed.error) return <ErrorNotice>{venueError(rpcCode(listed.error))}</ErrorNotice>;
  if (cities.error) throw new Error(`could not list cities: ${cities.error.code}`);

  if (partners.error) throw new Error(`admin_partners failed: ${partners.error.code}`);

  const venues = listed.data as unknown as AdminVenue[];
  // Why a café may be closed without anyone having closed it here.
  const switchedOff = new Set(
    (partners.data as unknown as AdminPartner[]).filter((p) => !p.is_active).map((p) => p.id),
  );
  const supply = supplyByCity(cities.data, venues);
  const cityName = (cityCode: string) =>
    cities.data.find((c) => c.code === cityCode)?.name ?? cityCode;
  const message = venueError(code);

  return (
    <div className="space-y-6">
      <PageHead
        context="Where dates happen, and when"
        title="Venues"
        actions={
          <Link href="/admin/venues/new" className={button.primary}>
            Add a café
          </Link>
        }
      />
      {message ? <ErrorNotice>{message}</ErrorNotice> : null}
      {supply
        .filter((city) => city.low)
        .map((city) => (
          <ErrorNotice key={city.code}>
            {city.name} has {city.free === 0 ? "no" : `only ${city.free}`} free{" "}
            {city.free === 1 ? "place" : "places"} in the next 7 days.{" "}
            {city.cafes === 0
              ? "Add a café and its times, or nobody there can book a date."
              : `Fewer than ${LOW_SUPPLY} leaves matched pairs with nothing to pick: add times below.`}
          </ErrorNotice>
        ))}

      {supply.length > 0 ? (
        <Figures
          items={supply.map((city) => ({
            value: city.free,
            label: `free places in ${city.name}, next 7 days`,
            note: `${city.cafes} open ${city.cafes === 1 ? "café" : "cafés"}`,
            urgent: city.low,
          }))}
        />
      ) : null}

      {venues.length === 0 ? (
        <Empty>No cafés yet. Add one, then give it times.</Empty>
      ) : (
        <table className="table text-sm">
          <thead>
            <tr>
              <th scope="col">Café</th>
              <th scope="col">Area</th>
              <th scope="col">City</th>
              <th scope="col">Free places, 7 days</th>
              <th scope="col">State</th>
            </tr>
          </thead>
          <tbody>
            {venues.map((venue) => (
              <tr key={venue.id}>
                <td data-label="Café">
                  <Link href={`/admin/venues/${venue.id}`} className={`${textLink} font-medium`}>
                    {venue.name}
                  </Link>
                </td>
                <td data-label="Area">{venue.area}</td>
                <td data-label="City">{cityName(venue.city_code)}</td>
                <td
                  data-label="Free places, 7 days"
                  className={venue.is_active && venue.free_slots_7d === 0 ? "text-accent-text" : ""}
                >
                  {venue.free_slots_7d}
                </td>
                <td data-label="State">
                  {[
                    venue.is_active ? "Open" : "Closed",
                    venue.partner_id && switchedOff.has(venue.partner_id) ? "partner switched off" : null,
                    venue.is_test ? "test café" : null,
                    venue.can_be_told ? null : "no contact",
                  ]
                    .filter(Boolean)
                    .join(" · ")}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
    </div>
  );
}
