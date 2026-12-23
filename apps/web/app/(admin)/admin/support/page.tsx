import type { Metadata } from "next";
import Link from "next/link";
import { ActionForm } from "@/components/action-form";
import { Badge } from "@/components/badge";
import { button, input, textLink } from "@/components/button";
import { Empty, ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { labelText } from "@/components/staff-forms";
import { SubmitButton } from "@/components/submit-button";
import { dueWords, telUrl } from "@/lib/admin/safety";
import {
  inSupportView,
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
import { formatDateTime, waitingFor, words } from "@/lib/format";
import { supportRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";
import { replyToMessage } from "./actions";

export const metadata: Metadata = { title: "Support" };

function Message({ item, view, viewer }: { item: SupportItem; view: SupportView; viewer: string }) {
  const headingId = `message-${item.request_id}`;
  const replyId = `reply-${item.request_id}`;
  const member = item.member;
  const grievance = item.topic === "grievance";

  return (
    <article aria-labelledby={headingId} className="border-b border-hairline py-4">
      <div className="flex flex-wrap items-center gap-2">
        <Badge tone={grievance ? "strong" : item.topic === "safety" ? "warn" : "quiet"}>
          {topicWords(item.topic)}
        </Badge>
        {item.overdue ? <Badge tone="urgent">Past its time</Badge> : null}
        {item.respond_by === null ? <Badge>Answered, still open</Badge> : null}
      </div>
      <h2 id={headingId} className="mt-2 font-serif text-[26px] leading-tight">
        {item.reference}
        {member?.first_name ? `: ${member.first_name}` : ""}
      </h2>
      <p className="text-xs text-ink2">
        Sent {waitingFor(item.created_at)} ago, {formatDateTime(item.created_at)}
        {item.respond_by ? (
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
          <span className="text-ink2">{words(member.state)}</span>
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

      {item.replies.length > 0 ? (
        <ul className="mt-3 max-w-prose border-l border-hairline pl-3 text-sm" aria-label="Replies sent">
          {item.replies.map((reply) => (
            <li key={reply.at} className="py-1">
              <span className="block text-xs text-ink2">
                {reply.by === viewer ? "You" : "A colleague"}, {formatDateTime(reply.at)}
              </span>
              <span className="break-words whitespace-pre-wrap">{reply.text}</span>
            </li>
          ))}
        </ul>
      ) : null}

      <div className="mt-2 max-w-xl [&>details]:border-b-0">
        <ActionForm
          // Comes back folded and empty once a reply has gone.
          key={item.replies.length}
          action={replyToMessage}
          summary={item.replies.length > 0 ? "Reply again" : "Reply"}
        >
          <input type="hidden" name="request_id" value={item.request_id} />
          <input type="hidden" name="show" value={view} />
          <p className="text-sm">
            They get it in the app, and by email too if they gave one. Don&apos;t ask for passwords,
            codes or ID numbers.
          </p>
          <div>
            <label htmlFor={replyId} className={labelText}>
              Reply
            </label>
            <textarea
              id={replyId}
              name="text"
              required
              maxLength={2000}
              className={`${input} min-h-24 side:min-h-24`}
            />
          </div>
          <label className="flex min-h-11 items-center gap-2 text-sm">
            <input type="checkbox" name="close" value="yes" className="size-5 shrink-0" />
            Close the message after sending
          </label>
          <SubmitButton className={button.primary}>Send reply</SubmitButton>
        </ActionForm>
      </div>
    </article>
  );
}

export default async function SupportPage({ searchParams }: PageProps<"/admin/support">) {
  const viewer = await requireStaff(supportRoles);
  const params = await searchParams;
  const view = supportView(params.show);
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_support_queue");
  if (error) return <ErrorNotice>{supportError(rpcCode(error))}</ErrorNotice>;
  const items = data as unknown as SupportItem[];
  const late = items.filter((i) => i.overdue).length;
  const shown = inSupportView(items, view);
  const notice = supportNotice(params.done);

  return (
    <div className="space-y-5">
      <PageHead
        context={`${items.length} open · ${late} past their time · safety and grievances are owed an answer within 24 hours, others within 72`}
        title="Support"
      />
      {notice ? <Notice>{notice}</Notice> : null}

      <nav aria-label="Show" className="flex flex-wrap gap-2">
        {supportViews.map((tab) => (
          <Link
            key={tab.key}
            href={tab.key === "all" ? "/admin/support" : `/admin/support?show=${tab.key}`}
            aria-current={tab.key === view ? "page" : undefined}
            className={tab.key === view ? button.primary : button.quiet}
          >
            {tab.label} ({inSupportView(items, tab.key).length})
          </Link>
        ))}
      </nav>

      {shown.length === 0 ? (
        <Empty>Nothing is waiting.</Empty>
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
