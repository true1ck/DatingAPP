// What a host may see comes from the partner RPCs alone (docs/api.md, section 10).

import { cache } from "react";
import { rpcCode } from "@/lib/errors";
import type { Dashboard, PartnerCode, PartnerEvent } from "@/lib/rpc/partners";
import { createClient } from "@/lib/supabase/server";

function failed(name: string, error: { code?: string; message: string }): never {
  throw new Error(`${name} failed: ${rpcCode(error)}`);
}

export const getDashboard = cache(async (): Promise<Dashboard> => {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("partner_dashboard");
  if (error) failed("partner_dashboard", error);
  return data as unknown as Dashboard;
});

export const getEvents = cache(async (): Promise<PartnerEvent[]> => {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("partner_events_list");
  if (error) failed("partner_events_list", error);
  return data as unknown as PartnerEvent[];
});

export async function findEvent(id: string): Promise<PartnerEvent | undefined> {
  return (await getEvents()).find((event) => event.event_id === id);
}

export const getCodes = cache(async (): Promise<PartnerCode[]> => {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("partner_codes_list");
  if (error) failed("partner_codes_list", error);
  return data as unknown as PartnerCode[];
});

/** Active cafés in the host's city, as the venue picker lists them. */
export async function getVenues(): Promise<{ id: string; name: string }[]> {
  const { partner } = await getDashboard();
  const supabase = await createClient();
  const [venues, areas] = await Promise.all([
    supabase
      .from("venues")
      .select("id, name, area_id")
      .eq("city_code", partner.city_code)
      .eq("is_active", true)
      .order("name"),
    supabase.from("areas").select("id, name").eq("city_code", partner.city_code),
  ]);
  if (venues.error) failed("venues", venues.error);
  if (areas.error) failed("areas", areas.error);
  return venues.data.map((venue) => ({
    id: venue.id,
    name: [venue.name, areas.data.find((a) => a.id === venue.area_id)?.name]
      .filter(Boolean)
      .join(", "),
  }));
}
