import type { Metadata } from "next";
import Link from "next/link";
import { Badge } from "@/components/badge";
import { textLink } from "@/components/button";
import { Figures } from "@/components/figures";
import { ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { ReasonForm } from "@/components/staff-forms";
import {
  exportWords,
  supportError,
  supportNotice,
  type DataRequests,
  type Deletion,
} from "@/lib/admin/support";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { formatDate, formatDateTime, words } from "@/lib/format";
import { hasRole, ownerOnly, privacyRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";
import { eraseMember } from "./actions";

export const metadata: Metadata = { title: "Data requests" };

const heading = "border-b border-ink pb-1 font-serif text-[28px] leading-tight";
const name = (first: string | null) => first || "Unnamed";

function Member({ id, firstName }: { id: string | null; firstName: string | null }) {
  if (!id) return <span className="text-ink2">Erased</span>;
  return (
    <Link href={`/admin/members/${id}`} className={textLink}>
      {name(firstName)}
    </Link>
  );
}

function Scheduled({ item, owner }: { item: Deletion; owner: boolean }) {
  const headingId = `deletion-${item.user_id}`;
  return (
    <li aria-labelledby={headingId} className="border-b border-hairline py-3 text-sm">
      <p id={headingId} className="flex flex-wrap items-center gap-2">
        <Member id={item.user_id} firstName={item.first_name} />
        {item.held ? <Badge tone="warn">Waiting on a safety report or a date</Badge> : null}
      </p>
      <p className="text-xs text-ink2">
        {words(item.state)}
        {item.requested_at ? ` · asked ${formatDateTime(item.requested_at)}` : " · unused for a year"}
        {" · "}
        to be erased {formatDate(item.hard_delete_on)}
      </p>
      {owner ? (
        <div className="max-w-xl [&>details]:border-b-0">
          <ReasonForm
            id={`erase-${item.user_id}`}
            summary="Erase now"
            effect="The account is erased tonight instead of on that date. They can no longer take it back, and it can't be undone."
            confirm="Erase now"
            danger
            fields={{ user_id: item.user_id }}
            action={eraseMember}
          />
        </div>
      ) : null}
    </li>
  );
}

export default async function DataRequestsPage({
  searchParams,
}: PageProps<"/admin/data-requests">) {
  const viewer = await requireStaff(privacyRoles);
  const { done } = await searchParams;
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_data_requests");
  if (error) return <ErrorNotice>{supportError(rpcCode(error))}</ErrorNotice>;
  const requests = data as unknown as DataRequests;
  const failed = requests.exports.filter((e) => e.status === "failed").length;
  const owner = hasRole(viewer.roles, ownerOnly);
  const notice = supportNotice(done);

  return (
    <div className="space-y-8">
      <PageHead context="Copies of data and account deletion" title="Data requests" />
      {notice ? <Notice>{notice}</Notice> : null}
      <p className="max-w-prose text-sm">
        Copies and erasures run by themselves. Look here when someone asks what became of theirs, or
        when one has failed. A copy holds chats and ID details: an owner can download one only for a
        banned or deleted account, and everyone else downloads their own in the app.
      </p>

      <Figures
        items={[
          { value: failed, label: "copies that failed", urgent: failed > 0 },
          { value: requests.deletions.length, label: "erasures to come" },
          { value: requests.erased_last_30_days, label: "erased in the last 30 days" },
        ]}
      />

      <section aria-labelledby="exports" className="space-y-3">
        <h2 id="exports" className={heading}>
          Copies of data
        </h2>
        {requests.exports.length === 0 ? (
          <p className="text-sm text-ink2">None in the last 30 days.</p>
        ) : (
          <table className="table text-sm">
            <thead>
              <tr>
                <th scope="col">Member</th>
                <th scope="col">State</th>
                <th scope="col">Asked</th>
                <th scope="col">Finished</th>
                <th scope="col">Copy</th>
              </tr>
            </thead>
            <tbody>
              {requests.exports.map((item) => (
                <tr key={item.request_id}>
                  <td data-label="Member">
                    <Member id={item.user_id} firstName={item.first_name} />
                    {item.requested_by ? (
                      <span className="block text-xs text-ink2">asked for by {item.requested_by}</span>
                    ) : null}
                  </td>
                  <td
                    data-label="State"
                    className={item.status === "failed" ? "font-medium text-danger" : ""}
                  >
                    {exportWords(item.status)}
                    {item.error ? <span className="block break-words">{item.error}</span> : null}
                  </td>
                  <td data-label="Asked">{formatDateTime(item.requested_at)}</td>
                  <td data-label="Finished">
                    {item.completed_at ? formatDateTime(item.completed_at) : "Not yet"}
                  </td>
                  <td data-label="Copy">
                    {item.staff_can_download ? (
                      <a href={`/admin/data-requests/${item.request_id}/file`} className={textLink}>
                        Download
                      </a>
                    ) : item.sent_by_staff ? (
                      "An owner downloads it and sends it"
                    ) : item.status === "done" ? (
                      "They download it in the app; if the account is closed, make a copy from their member page"
                    ) : (
                      "Not ready"
                    )}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </section>

      <section aria-labelledby="deletions" className="space-y-3">
        <h2 id="deletions" className={heading}>
          Erasures to come
        </h2>
        {requests.deletions.length === 0 ? (
          <p className="text-sm text-ink2">Nothing is waiting to be erased.</p>
        ) : (
          <ul>
            {requests.deletions.map((item) => (
              <Scheduled key={item.user_id} item={item} owner={owner} />
            ))}
          </ul>
        )}
      </section>
    </div>
  );
}
