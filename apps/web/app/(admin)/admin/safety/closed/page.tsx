import type { Metadata } from "next";
import Link from "next/link";
import { textLink } from "@/components/button";
import { IncidentSummary } from "@/components/incident-summary";
import { Empty, ErrorNotice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { safetyError, type IncidentRecord } from "@/lib/admin/safety";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { safetyRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = { title: "Closed incidents" };

export default async function ClosedIncidentsPage() {
  await requireStaff(safetyRoles);
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_closed_incidents");
  if (error) return <ErrorNotice>{safetyError(rpcCode(error))}</ErrorNotice>;
  const incidents = data as unknown as IncidentRecord[];

  return (
    <div className="space-y-5">
      <div className="space-y-3">
        <Link href="/admin/safety" className={`${textLink} text-sm`}>
          Safety queue
        </Link>
        <PageHead context="The last 100, newest first" title="Closed incidents" />
      </div>
      {incidents.length === 0 ? (
        <Empty>No incident has been closed yet.</Empty>
      ) : (
        <ul className="border-t border-ink">
          {incidents.map((incident) => (
            <li key={incident.checkin_id} className="border-b border-hairline py-3">
              <IncidentSummary incident={incident} link />
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
