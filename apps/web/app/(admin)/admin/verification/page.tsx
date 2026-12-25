import type { Metadata } from "next";
import Link from "next/link";
import { AutoRefresh } from "@/components/auto-refresh";
import { Badge } from "@/components/badge";
import { button } from "@/components/button";
import { Empty, ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import {
  callHours,
  isLate,
  OVERDUE_HOURS,
  verificationError,
  verificationNotice,
} from "@/lib/admin/verification";
import { selfieNotice, selfieReasonWords, type SelfieQueue } from "@/lib/admin/trust";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { waitingFor } from "@/lib/format";
import { safetyRoles } from "@/lib/roles";
import { getVerificationQueue } from "@/lib/rpc/verification";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = { title: "Identity checks" };

export default async function VerificationPage({ searchParams }: PageProps<"/admin/verification">) {
  await requireStaff(safetyRoles);
  const { done } = await searchParams;
  const { checks, error } = await getVerificationQueue();
  if (error) return <ErrorNotice>{verificationError(rpcCode(error))}</ErrorNotice>;
  const late = checks.filter((c) => isLate(c.waiting_since)).length;
  const notice = verificationNotice(done) ?? selfieNotice(done);
  const supabase = await createClient();
  const again = await supabase.rpc("admin_selfie_checks");
  if (again.error) return <ErrorNotice>{verificationError(rpcCode(again.error))}</ErrorNotice>;
  const selfies = again.data as unknown as SelfieQueue;

  return (
    <div className="space-y-5">
      <AutoRefresh seconds={60} />
      <PageHead
        context={`${checks.length} waiting for a call · ${late} over ${OVERDUE_HOURS} hours`}
        title="Identity checks"
      />
      {notice ? <Notice>{notice}</Notice> : null}
      <p className="max-w-prose text-sm">
        Nobody can use Mila until someone has seen their ID on a short video call. They have sent a
        selfie and are waiting for you, longest first. The app told them to expect the call
        {checks[0] ? ` between ${callHours(checks[0].call_window)}, India time` : " during calling hours"}.
      </p>

      {checks.length === 0 ? (
        <Empty>Nobody is waiting for a call.</Empty>
      ) : (
        <table className="table text-sm">
          <thead>
            <tr>
              <th scope="col">Number</th>
              <th scope="col">Name</th>
              <th scope="col">Waiting</th>
              <th scope="col">Try today</th>
              <th scope="col">Missed calls</th>
              <th scope="col">
                <span className="sr-only">Call</span>
              </th>
            </tr>
          </thead>
          <tbody>
            {checks.map((check) => (
              <tr key={check.verification_id}>
                <td data-label="Number" className="tabular-nums">
                  {check.phone_e164 ?? "No number"}
                </td>
                <td data-label="Name">{check.first_name ?? "Not asked yet"}</td>
                <td data-label="Waiting">
                  <span className="inline-flex flex-wrap items-center justify-end gap-2">
                    {waitingFor(check.waiting_since)}
                    {isLate(check.waiting_since) ? <Badge tone="urgent">Late</Badge> : null}
                    {check.claim ? (
                      <Badge tone="strong">
                        {check.claim.mine ? "You're calling" : `With ${check.claim.by ?? "a colleague"}`}
                      </Badge>
                    ) : null}
                  </span>
                </td>
                <td data-label="Try today">{check.attempts} of 3</td>
                <td data-label="Missed calls">
                  {check.missed_calls > 0 && check.last_call_at
                    ? `${check.missed_calls}, last ${waitingFor(check.last_call_at)} ago`
                    : "None"}
                </td>
                <td>
                  <Link
                    href={`/admin/verification/${check.verification_id}`}
                    className={button.quiet}
                    aria-label={`Open the check for ${check.phone_e164 ?? "this person"}`}
                  >
                    Open
                  </Link>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      )}

      <section aria-labelledby="again" className="space-y-3 pt-4">
        <h2 id="again" className="border-b border-ink pb-1 font-serif text-[28px] leading-tight">
          New selfies from members
        </h2>
        <p className="max-w-prose text-sm">
          Asked for after most photos changed, after &quot;didn&apos;t match their profile&quot;,
          once a year, or by staff. Compare each with the photos; no call is needed unless you are
          unsure.
          {selfies.not_sent > 0 ? ` ${selfies.not_sent} asked and not sent yet.` : ""}
        </p>
        {selfies.waiting.length === 0 ? (
          <Empty>No new selfie is waiting.</Empty>
        ) : (
          <table className="table text-sm">
            <thead>
              <tr>
                <th scope="col">Name</th>
                <th scope="col">Why</th>
                <th scope="col">Waiting</th>
                <th scope="col">
                  <span className="sr-only">Check</span>
                </th>
              </tr>
            </thead>
            <tbody>
              {selfies.waiting.map((selfie) => (
                <tr key={selfie.check_id}>
                  <td data-label="Name">{selfie.first_name ?? "Unnamed"}</td>
                  <td data-label="Why">{selfieReasonWords(selfie.reason)}</td>
                  <td data-label="Waiting">{waitingFor(selfie.selfie_at)}</td>
                  <td>
                    <Link
                      href={`/admin/verification/again/${selfie.check_id}`}
                      className={button.quiet}
                      aria-label={`Check the new selfie of ${selfie.first_name ?? "this member"}`}
                    >
                      Open
                    </Link>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </section>
    </div>
  );
}
