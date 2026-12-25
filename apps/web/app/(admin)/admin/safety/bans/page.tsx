import type { Metadata } from "next";
import Link from "next/link";
import { Badge } from "@/components/badge";
import { input, textLink } from "@/components/button";
import { MemberSearch } from "@/components/member-search";
import { Empty, ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { ReplyForm } from "@/components/reply-form";
import { ReasonForm } from "@/components/staff-forms";
import {
  auditNote,
  auditWords,
  memberError,
  memberNotice,
  type RestrictedMember,
} from "@/lib/admin/members";
import { telUrl } from "@/lib/admin/safety";
import type { StaffMember } from "@/lib/admin/staff";
import { supportNotice, topicWords } from "@/lib/admin/support";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { formatDateTime } from "@/lib/format";
import { hasRole, ownerOnly, safetyRoles } from "@/lib/roles";
import { getCities } from "@/lib/rpc/cities";
import { getPublicConfig } from "@/lib/rpc/public";
import { createClient } from "@/lib/supabase/server";
import {
  reopenProfile,
  unbanMember,
  unblockUnderage,
  unsuspendMember,
} from "../../members/actions";

export const metadata: Metadata = { title: "Bans and appeals" };

/** A refusal as under age is a block on the number: the account is already gone. */
function Unblock() {
  return (
    <div className="max-w-xl">
      <ReasonForm
        id="unblock-reason"
        summary="Someone was refused as under 21 by mistake"
        effect="Lifts the 90-day block on their number so they can sign up again. Check their age first: see their ID on a call. The change is logged."
        label="How you know it was a mistake"
        confirm="Lift the block"
        fields={{ back: "bans" }}
        action={unblockUnderage}
      >
        <div>
          <label htmlFor="unblock-phone" className="mb-1 block text-xs font-medium text-ink2">
            Their mobile number
          </label>
          <input
            id="unblock-phone"
            name="phone"
            type="tel"
            inputMode="tel"
            autoComplete="off"
            required
            className={input}
          />
        </div>
      </ReasonForm>
    </div>
  );
}

const heading = "border-b border-ink pb-1 font-serif text-[28px] leading-tight";

const decisions = [
  "profile_reject",
  "profile_reopened",
  "member_banned",
  "member_unbanned",
  "member_suspended",
  "member_unsuspended",
];

/** Recent decisions, lifted ones included, from the audit log only owners can read. */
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

  if (log.data.length === 0) {
    return <p className="text-sm text-ink2">Nobody has been banned, suspended or refused.</p>;
  }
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
            <td data-label="Decision">{auditWords(entry.action, entry.meta as Record<string, unknown> | null)}</td>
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

const held = {
  banned: { badge: "Banned", tone: "urgent" },
  suspended: { badge: "Suspended", tone: "warn" },
  rejected: { badge: "Profile refused", tone: "warn" },
} as const;

/** Still waiting on us: nothing sent, or they wrote again after our answer. */
const unanswered = (appeal: RestrictedMember["appeals"][number]) =>
  appeal.status === "open" && appeal.replies.at(-1)?.from !== "mila";

function Restricted({ member }: { member: RestrictedMember }) {
  const id = `member-${member.user_id}`;
  const { badge, tone } = held[member.status];
  const who = member.first_name || "Unnamed";
  return (
    <article aria-labelledby={id} className="space-y-2 border-b border-hairline py-4">
      <div className="flex flex-wrap items-center gap-2">
        <Badge tone={tone}>{badge}</Badge>
        {member.appeals.some(unanswered) ? (
          <Badge tone="strong">Has written and had no answer</Badge>
        ) : null}
      </div>
      <h3 id={id} className="font-serif text-[26px] leading-tight break-words">
        {who}
        {member.phone_e164 ? `, ${member.phone_e164}` : ""}
      </h3>
      <p className="text-sm">
        Since {formatDateTime(member.since)}
        {member.by?.email ? `, by ${member.by.email}` : ""}.{" "}
        {member.reason ? <span className="break-words">Reason: {member.reason}</span> : null}
      </p>
      <p className="flex flex-wrap gap-x-4 text-sm">
        <Link href={`/admin/members/${member.user_id}`} className={textLink} aria-describedby={id}>
          Member page
        </Link>
        {member.phone_e164 ? (
          <a href={telUrl(member.phone_e164)} className={textLink}>
            Call
          </a>
        ) : null}
      </p>

      {member.history.length > 1 ? (
        <ul className="border-l border-hairline pl-3 text-sm" aria-label={`Earlier decisions about ${who}`}>
          {member.history.map((entry) => (
            <li key={`${entry.at}-${entry.action}`}>
              {auditWords(entry.action)} {formatDateTime(entry.at)}
              {entry.by ? ` by ${entry.by}` : ""}
              {entry.reason ? <span className="block break-words text-ink2">{entry.reason}</span> : null}
            </li>
          ))}
        </ul>
      ) : null}

      {member.appeals.map((appeal) => (
        <div key={appeal.request_id} className="border-l border-ink pl-3 text-sm">
          <p className="text-xs text-ink2">
            {appeal.reference} · {topicWords(appeal.topic)} · {formatDateTime(appeal.created_at)}
            {appeal.status === "closed" ? " · closed" : ""}
          </p>
          <p className="max-w-prose break-words whitespace-pre-wrap">{appeal.message}</p>
          {appeal.replies.map((reply) => (
            <p key={reply.at} className="mt-1 max-w-prose break-words whitespace-pre-wrap text-ink2">
              {reply.from === "mila" ? "Answered" : "They wrote"} {formatDateTime(reply.at)}:{" "}
              {reply.text}
            </p>
          ))}
          {appeal.status === "open" ? (
            <div className="max-w-xl [&>details]:border-b-0">
              <ReplyForm
                key={appeal.replies.length}
                requestId={appeal.request_id}
                closed
                summary={`Reply to ${appeal.reference}`}
                fields={{ back: "bans", seen: String(appeal.replies.length) }}
              />
            </div>
          ) : null}
        </div>
      ))}

      <div className="max-w-xl [&>details]:border-b-0">
        {member.status === "rejected" ? (
          <ReasonForm
            id={`reopen-${member.user_id}`}
            summary="Let them try again"
            effect="They are told, and can change their profile and send it in once more."
            confirm="Reopen the profile"
            fields={{ user_id: member.user_id, back: "bans" }}
            action={reopenProfile}
          />
        ) : member.status === "banned" ? (
          <ReasonForm
            id={`unban-${member.user_id}`}
            summary="Lift the ban"
            effect="Their account returns to how it was and they can sign in again within about a minute. Cancelled dates and refunds don't come back."
            confirm="Lift ban"
            fields={{ user_id: member.user_id, back: "bans" }}
            action={unbanMember}
          />
        ) : (
          <ReasonForm
            id={`unsuspend-${member.user_id}`}
            summary="Lift the suspension"
            effect="They can be introduced, book and write again, and are told. Dates cancelled while they were suspended stay cancelled."
            confirm="Lift suspension"
            fields={{ user_id: member.user_id, back: "bans" }}
            action={unsuspendMember}
          />
        )}
      </div>
    </article>
  );
}

export default async function BansPage({ searchParams }: PageProps<"/admin/safety/bans">) {
  const viewer = await requireStaff(safetyRoles);
  const { done } = await searchParams;
  const supabase = await createClient();
  const [listed, config] = await Promise.all([
    supabase.rpc("admin_restricted_members"),
    getPublicConfig(),
  ]);
  if (listed.error) return <ErrorNotice>{memberError(rpcCode(listed.error))}</ErrorNotice>;
  const members = listed.data as unknown as RestrictedMember[];
  const contacts = [config?.grievance_officer?.email, config?.support_email].filter(Boolean);
  const notice = memberNotice(done) ?? supportNotice(done);

  return (
    <div className="space-y-8">
      <div className="space-y-3">
        <Link href="/admin/safety" className={`${textLink} text-sm`}>
          Safety queue
        </Link>
        <PageHead context="Who is held back, and asking to come back" title="Bans and appeals" />
      </div>
      {notice ? <Notice>{notice}</Notice> : null}

      <p className="max-w-prose text-sm">
        A suspended or banned member can write to support from the app while still signed in, and it
        shows here. A banned person can&apos;t sign in again, so a later appeal arrives outside the
        app
        {contacts.length > 0 ? `, at ${contacts.join(" or ")}` : ""}: find them below by their phone
        number. Someone whose profile was refused can also write from the app. Lifting a ban or a
        suspension doesn&apos;t bring cancelled dates or refunds back.
      </p>

      <section aria-labelledby="held" className="space-y-3">
        <h2 id="held" className={heading}>
          Banned, suspended and refused now ({members.length})
        </h2>
        {members.length === 0 ? (
          <Empty>Nobody is banned, suspended or refused.</Empty>
        ) : (
          <div>
            {members.map((member) => (
              <Restricted key={member.user_id} member={member} />
            ))}
          </div>
        )}
      </section>

      <MemberSearch label="Find the person appealing" cities={await getCities()} />

      {hasRole(viewer.roles, ownerOnly) ? <Unblock /> : null}

      {hasRole(viewer.roles, ownerOnly) ? (
        <section aria-labelledby="recent" className="space-y-3">
          <h2 id="recent" className={heading}>
            Recent decisions
          </h2>
          <Recent viewer={viewer.userId} />
        </section>
      ) : null}
    </div>
  );
}
