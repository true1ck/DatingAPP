import type { Metadata } from "next";
import Link from "next/link";
import { textLink } from "@/components/button";
import { PageHead } from "@/components/page-head";
import { VenueForm } from "@/components/venue-form";
import { requireStaff } from "@/lib/auth";
import { ownerOnly } from "@/lib/roles";
import type { AdminPartner } from "@/lib/rpc/partners";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = { title: "Add a café" };

export default async function NewVenuePage() {
  await requireStaff(ownerOnly);
  const supabase = await createClient();
  const [cities, areas, partners] = await Promise.all([
    supabase.from("cities").select("code, name").order("code"),
    supabase.from("areas").select("id, city_code, name").order("name"),
    supabase.rpc("admin_partners"),
  ]);
  if (cities.error) throw new Error(`could not list cities: ${cities.error.code}`);
  if (areas.error) throw new Error(`could not list areas: ${areas.error.code}`);
  if (partners.error) throw new Error(`could not list partners: ${partners.error.code}`);

  return (
    <div className="space-y-6">
      <PageHead
        context={
          <Link href="/admin/venues" className={textLink}>
            All venues
          </Link>
        }
        title="Add a café"
      />
      <VenueForm
        cities={cities.data}
        areas={areas.data}
        partners={partners.data as unknown as AdminPartner[]}
      />
    </div>
  );
}
