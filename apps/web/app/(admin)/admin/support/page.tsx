import type { Metadata } from "next";
import Link from "next/link";
import { Badge } from "@/components/badge";
import { button, textLink } from "@/components/button";
import { Empty, ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { ReplyForm } from "@/components/reply-form";
import { ReasonForm } from "@/components/staff-forms";
import { SubmitButton } from "@/components/submit-button";
import { SupportThread } from "@/components/support-thread";
import { dueWords, telUrl } from "@/lib/admin/safety";
import { shownState } from "@/lib/admin/members";
import {
  inSupportView,
  mayCloseUnanswered,
  supportError,
  supportNotice,
  supportView,
  supportViews,
  topicWords,
  type SupportItem,
  type SupportView,
} from "@/lib/admin/support";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { formatDateTime, waitingFor } from "@/lib/format";
import { supportRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";
import { claimMessage, closeMessage } from "./actions";

export const metadata: Metadata = { title: "Support" };

function Message({ item, view, viewer }: { item: SupportItem; view: SupportView; viewer: string }) {
  const headingId = `message-${item.request_id}`;
  const member = item.member;
  const grievance = item.topic === "grievance";
  const open = item.status === "open";
  const held = item.claim && !item.claim.mine ? item.claim : null;

  return (
    <article aria-labelledby={headingId} className="border-b border-hairline py-4">
      <div className="flex flex-wrap items-center gap-2">
        <Badge tone={grievance ? "strong" : item.topic === "safety" ? "warn" : "quiet"}>
          {topicWords(item.topic)}
        </Badge>
        {open && item.overdue ? <Badge tone="urgent">Past its time</Badge> : null}
        {open && item.respond_by === null ? <Badge>Answered, still open</Badge> : null}
        {member?.state === "banned" ? (
          <Badge tone="urgent">Banned</Badge>
        ) : member?.suspended ? (
          <Badge tone="urgent">Suspended</Badge>
        ) : null}
        {member?.refused ? <Badge tone="warn">Profile refused</Badge> : null}
        {open && item.claim ? (
          <Badge tone="strong">
            {item.claim.mine ? "You're answering" : `${item.claim.by ?? "A colleague"} is answering`}
          </Badge>
        ) : null}
      </div>
      <h2 id={headingId} className="mt-2 font-serif text-[26px] leading-tight">
        {item.reference}
        {member?.first_name ? `: ${member.first_name}` : ""}
      </h2>
      <p className="text-xs text-ink2">
        Sent {waitingFor(item.created_at)} ago, {formatDateTime(item.created_at)}
        {open && item.respond_by ? (
          <>
            {" · "}
            <span className={item.overdue ? "font-medium text-danger" : ""}>
              {grievance ? "Grievance " : ""}
              {dueWords(item.respond_by)} ({formatDateTime(item.respond_by)})
            </span>
          </>
        ) : null}
      </p>
      <p className="mt-2 max-w-prose text-sm break-words whitespace-pre-wrap">{item.message}</p>

      {member ? (
        <p className="mt-2 flex flex-wrap items-center gap-x-3 text-sm">
          <Link href={`/admin/members/${member.id}`} className={textLink} aria-describedby={headingId}>
            Member page
          </Link>
          <span className="text-ink2">{shownState(member)}</span>
          {member.phone_e164 ? (
            <a href={telUrl(member.phone_e164)} className={textLink}>
              {member.phone_e164}
            </a>
          ) : null}
          {member.email ? (
            <a href={`mailto:${member.email}`} className={`${textLink} break-all`}>
              {member.email}
            </a>
          ) : null}
        </p>
      ) : (
        <p className="mt-2 text-sm text-ink2">
          The account has been erased, so a reply reaches nobody in the app.
        </p>
      )}

      <SupportThread replies={item.replies} viewer={viewer} />

      {open ? (
        <div className="mt-2 max-w-xl space-y-2 [&_details]:border-b-0">
          {item.claim?.mine ? null : (
            <form action={claimMessage}>
              <input type="hidden" name="request_id" value={item.request_id} />
              <input type="hidden" name="show" value={view} />
              {held ? <input type="hidden" name="take_over" value="yes" /> : null}
              <SubmitButton className={button.quiet}>
                {held ? "Take it over" : "I'm answering this"}
              </SubmitButton>
            </form>
          )}
          <ReplyForm
            // Comes back folded and empty once something new is in the thread.
            key={item.replies.length}
            requestId={item.request_id}
            closed={item.member?.state === "banned"}
            summary={item.replies.length > 0 ? "Reply again" : "Reply"}
            fields={{ show: view, seen: String(item.replies.length) }}
          />
          {mayCloseUnanswered(item) ? (
            <ReasonForm
              id={`close-${item.request_id}`}
              summary="Close without replying"
              effect="Nothing is sent to them. It moves to the closed list with your reason."
              confirm="Close it"
              fields={{ request_id: item.request_id, show: view }}
              action={closeMessage}
            />
          ) : null}
        </div>
      ) : (
        <p className="mt-2 text-sm text-ink2">
          Closed{item.closed_at ? ` ${formatDateTime(item.closed_at)}` : ""}
          {item.closed_by ? ` by ${item.closed_by}` : ""}
          {item.close_note ? `, without a reply: ${item.close_note}` : "."}
        </p>
      )}
    </article>
  );
}

export default async function SupportPage({ searchParams }: PageProps<"/admin/support">) {
  const viewer = await requireStaff(supportRoles);
  const params = await searchParams;
  const view = supportView(params.show);
  const closed = params.closed === "1";
  const supabase = await createClient();
  const { data, error } = await supabase.rpc(closed ? "admin_support_closed" : "admin_support_queue");
  if (error) return <ErrorNotice>{supportError(rpcCode(error))}</ErrorNotice>;
  const items = data as unknown as SupportItem[];
  const late = items.filter((i) => i.overdue).length;
  const shown = inSupportView(items, view);
  const notice = supportNotice(params.done);
  const problem = supportError(params.error);
  const tabHref = (key: SupportView) => {
    const query = new URLSearchParams({
      ...(closed ? { closed: "1" } : {}),
      ...(key === "all" ? {} : { show: key }),
    }).toString();
    return query ? `/admin/support?${query}` : "/admin/support";
  };

  return (
    <div className="space-y-5">
      <PageHead
        context={
          closed
            ? "Closed messages, the last 100, newest first"
            : `${items.length} open · ${late} past their time · safety and grievances are owed an answer within 24 hours, others within 72`
        }
        title="Support"
        actions={
          <Link href={closed ? "/admin/support" : "/admin/support?closed=1"} className={button.quiet}>
            {closed ? "Open messages" : "Closed messages"}
          </Link>
        }
      />
      {notice ? <Notice>{notice}</Notice> : null}
      {problem ? <ErrorNotice>{problem}</ErrorNotice> : null}
      {viewer.roles.includes("owner") || viewer.roles.includes("support") ? null : (
        <p className="text-sm">
          You see the messages about safety, and those from people who are suspended or refused.
        </p>
      )}

      <nav aria-label="Show" className="flex flex-wrap gap-2">
        {supportViews.map((tab) => (
          <Link
            key={tab.key}
            href={tabHref(tab.key)}
            aria-current={tab.key === view ? "page" : undefined}
            className={tab.key === view ? button.primary : button.quiet}
          >
            {tab.label} ({inSupportView(items, tab.key).length})
          </Link>
        ))}
      </nav>

      {shown.length === 0 ? (
        <Empty>{closed ? "Nothing has been closed." : "Nothing is waiting."}</Empty>
      ) : (
        <div className="border-t border-ink">
          {shown.map((item) => (
            <Message key={item.request_id} item={item} view={view} viewer={viewer.userId} />
          ))}
        </div>
      )}
    </div>
  );
}
