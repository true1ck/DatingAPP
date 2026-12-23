import type { Metadata } from "next";
import Link from "next/link";
import { textLink } from "@/components/button";
import { PageHead } from "@/components/page-head";
import { PartnerForm } from "@/components/partner-form";
import { requireStaff } from "@/lib/auth";
import { ownerOnly } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = { title: "Add a partner" };

export default async function NewPartnerPage() {
  await requireStaff(ownerOnly);
  const supabase = await createClient();
  const cities = await supabase.from("cities").select("code, name").order("name");
  if (cities.error) throw new Error(`could not list cities: ${cities.error.code}`);

  return (
    <div className="space-y-6">
      <PageHead
        context={
          <Link href="/admin/partners" className={textLink}>
            All partners
          </Link>
        }
        title="Add a partner"
      />
      <PartnerForm cities={cities.data} />
    </div>
  );
}
