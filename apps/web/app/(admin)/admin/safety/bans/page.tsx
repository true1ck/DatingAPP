import type { Metadata } from "next";
import Link from "next/link";
import { textLink } from "@/components/button";
import { MemberSearch } from "@/components/member-search";
import { PageHead } from "@/components/page-head";
import { auditNote, auditWords } from "@/lib/admin/members";
import type { StaffMember } from "@/lib/admin/staff";
import { requireStaff } from "@/lib/auth";
import { formatDateTime } from "@/lib/format";
import { hasRole, ownerOnly, safetyRoles } from "@/lib/roles";
import { getPublicConfig } from "@/lib/rpc/public";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = { title: "Bans and appeals" };

const decisions = [
  "member_banned",
  "member_unbanned",
  "member_suspended",
  "member_unsuspended",
];

/** Recent bans and suspensions, from the audit log only owners can read. */
async function Recent({ viewer }: { viewer: string }) {
  const supabase = await createClient();
  const [log, staff] = await Promise.all([
    supabase
      .from("audit_log")
      .select("id, created_at, action, target_id, actor_id, meta")
      .in("action", decisions)
      .order("id", { ascending: false })
      .limit(50),
    supabase.rpc("admin_staff"),
  ]);
  if (log.error) throw new Error(`audit_log failed: ${log.error.code}`);
  if (staff.error) throw new Error(`admin_staff failed: ${staff.error.code}`);
  const emails = new Map(
    (staff.data as unknown as StaffMember[]).map((s) => [s.user_id, s.email]),
  );
  const by = (id: string | null) =>
    id === viewer ? "you" : ((id && emails.get(id)) ?? "a former staff member");

  if (log.data.length === 0) return <p className="text-sm text-ink2">Nobody has been banned or suspended.</p>;
  return (
    <table className="table text-sm">
      <thead>
        <tr>
          <th scope="col">When</th>
          <th scope="col">Decision</th>
          <th scope="col">Reason</th>
          <th scope="col">By</th>
          <th scope="col">Member</th>
        </tr>
      </thead>
      <tbody>
        {log.data.map((entry) => (
          <tr key={entry.id}>
            <td data-label="When">{formatDateTime(entry.created_at)}</td>
            <td data-label="Decision">{auditWords(entry.action)}</td>
            <td data-label="Reason" className="max-w-sm break-words">
              {auditNote(entry.meta as Record<string, unknown> | null) ?? ""}
            </td>
            <td data-label="By">{by(entry.actor_id)}</td>
            <td data-label="Member">
              {entry.target_id ? (
                <Link href={`/admin/members/${entry.target_id}`} className={textLink}>
                  Open member
                </Link>
              ) : null}
            </td>
          </tr>
        ))}
      </tbody>
    </table>
  );
}

export default async function BansPage() {
  const viewer = await requireStaff(safetyRoles);
  const config = await getPublicConfig();
  const contacts = [config?.grievance_officer?.email, config?.support_email].filter(Boolean);
  const heading = "border-b border-ink pb-1 font-serif text-[28px] leading-tight";

  return (
    <div className="space-y-8">
      <div className="space-y-3">
        <Link href="/admin/safety" className={`${textLink} text-sm`}>
          Safety queue
        </Link>
        <PageHead context="Who was held back, and asking to come back" title="Bans and appeals" />
      </div>

      <section aria-labelledby="appeals" className="max-w-prose space-y-2 text-sm">
        <h2 id="appeals" className={heading}>
          Appeals
        </h2>
        <p>
          A banned person can&apos;t sign in, so an appeal arrives outside the app
          {contacts.length > 0 ? `, at ${contacts.join(" or ")}` : ""}. Find them by their phone
          number, read what happened on their member page, and lift the ban there with a note. Their
          account returns to how it was; cancelled dates and refunds don&apos;t come back.
        </p>
      </section>

      <MemberSearch label="Find the person appealing" />

      <section aria-labelledby="recent" className="space-y-3">
        <h2 id="recent" className={heading}>
          Recent decisions
        </h2>
        {hasRole(viewer.roles, ownerOnly) ? (
          <Recent viewer={viewer.userId} />
        ) : (
          <p className="text-sm text-ink2">
            Only owners can list past decisions. A member&apos;s own page shows theirs.
          </p>
        )}
      </section>
    </div>
  );
}
