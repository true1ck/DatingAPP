import type { Metadata } from "next";
import Link from "next/link";
import { Badge } from "@/components/badge";
import { button, textLink } from "@/components/button";
import { Empty, ErrorNotice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { kindLabel, partnerError, partnerState, sharePercent } from "@/lib/admin/partners";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { ownerOnly } from "@/lib/roles";
import type { AdminPartner } from "@/lib/rpc/partners";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = { title: "Partners" };

export default async function PartnersPage() {
  await requireStaff(ownerOnly);
  const supabase = await createClient();
  const [listed, cities] = await Promise.all([
    supabase.rpc("admin_partners"),
    supabase.from("cities").select("code, name"),
  ]);
  if (listed.error) return <ErrorNotice>{partnerError(rpcCode(listed.error))}</ErrorNotice>;
  if (cities.error) throw new Error(`could not list cities: ${cities.error.code}`);
  const partners = listed.data as unknown as AdminPartner[];

  return (
    <div className="space-y-6">
      <PageHead
        context="Hosts who run events and bring members"
        title="Partners"
        actions={
          <Link href="/admin/partners/new" className={button.primary}>
            Add a partner
          </Link>
        }
      />
      {partners.length === 0 ? (
        <Empty>No partners yet. Add one, vet them, then invite them to their dashboard.</Empty>
      ) : (
        <table className="table text-sm">
          <thead>
            <tr>
              <th scope="col">Partner</th>
              <th scope="col">Kind</th>
              <th scope="col">City</th>
              <th scope="col">State</th>
              <th scope="col">People</th>
              <th scope="col">Events</th>
              <th scope="col">Share</th>
            </tr>
          </thead>
          <tbody>
            {partners.map((partner) => {
              const state = partnerState(partner);
              return (
                <tr key={partner.id}>
                  <td data-label="Partner">
                    <Link href={`/admin/partners/${partner.id}`} className={`${textLink} font-medium`}>
                      {partner.name}
                    </Link>
                  </td>
                  <td data-label="Kind">{kindLabel(partner.kind)}</td>
                  <td data-label="City">
                    {cities.data.find((c) => c.code === partner.city_code)?.name ?? partner.city_code}
                  </td>
                  <td data-label="State">
                    <Badge tone={state.tone}>{state.label}</Badge>
                  </td>
                  <td data-label="People">{partner.users}</td>
                  <td data-label="Events">{partner.events}</td>
                  <td data-label="Share">
                    {sharePercent(partner.share_bps)} for {partner.share_months} months
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
      )}
    </div>
  );
}
