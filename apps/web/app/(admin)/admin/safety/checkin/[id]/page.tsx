import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { ActionForm } from "@/components/action-form";
import { AutoRefresh } from "@/components/auto-refresh";
import { Badge } from "@/components/badge";
import { button, input, textLink } from "@/components/button";
import { IncidentSummary } from "@/components/incident-summary";
import { ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { labelText } from "@/components/staff-forms";
import { SubmitButton } from "@/components/submit-button";
import {
  holderWords,
  categoryWords,
  checkinOutcomes,
  dueWords,
  helpWords,
  isOpen,
  mapsUrl,
  priorityWords,
  safetyError,
  safetyNotice,
  startsWords,
  telUrl,
  type CheckinRow,
  type IncidentRecord,
  type SafetyItem,
} from "@/lib/admin/safety";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { formatDateTime, waitingFor, words } from "@/lib/format";
import { safetyRoles } from "@/lib/roles";
import { getPublicConfig } from "@/lib/rpc/public";
import { getSafetyHolders, getSafetyQueue } from "@/lib/rpc/safety";
import { createClient } from "@/lib/supabase/server";
import { claimIncident, resolveCheckin } from "../../actions";

export const metadata: Metadata = { title: "Incident" };

const heading = "border-b border-ink pb-1 font-serif text-[28px] leading-tight";
const name = (person: { first_name: string | null } | null) => person?.first_name || "Unnamed";

function answered(row: CheckinRow | undefined): string {
  return row?.answer
    ? `Checked in "${words(row.answer)}" on ${formatDateTime(row.answered_at!)}.`
    : "Has not checked in.";
}

function happened(item: SafetyItem, own: CheckinRow | null): string {
  if (item.category === "need_help") {
    return helpWords(item.opened_at, item.date?.starts_at ?? null);
  }
  const due = own ? ` It was due ${formatDateTime(own.due_at)}.` : "";
  return item.category === "missed_offline"
    ? `They didn't check in while our server was off.${due}`
    : `They didn't answer their check-in.${due}`;
}

export default async function IncidentPage({
  params,
  searchParams,
}: PageProps<"/admin/safety/checkin/[id]">) {
  const viewer = await requireStaff(safetyRoles);
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const { done, error: code } = await searchParams;

  const supabase = await createClient();
  const [{ items, error }, row, config] = await Promise.all([
    getSafetyQueue(),
    supabase
      .from("date_checkins")
      .select("id, date_id, user_id, due_at, answered_at, answer")
      .eq("id", id)
      .maybeSingle(),
    getPublicConfig(),
  ]);
  if (error) return <ErrorNotice>{safetyError(rpcCode(error))}</ErrorNotice>;
  if (row.error) throw new Error(`date_checkins failed: ${row.error.code}`);

  const item = items.find((i) => i.item === "checkin" && i.id === id);
  if (!item) {
    if (!row.data) notFound();
    // Off the queue: what happened, how it ended and who took it stay here.
    const closed = await supabase.rpc("admin_incident", { checkin_id: id });
    if (closed.error) notFound();
    const incident = closed.data as unknown as IncidentRecord;
    return (
      <div className="space-y-4">
        <PageHead context="Incident" title="Closed" />
        {safetyNotice(done) ? <Notice>{safetyNotice(done)}</Notice> : null}
        <IncidentSummary incident={incident} />
        <p className="flex flex-wrap gap-x-5 gap-y-2 text-sm">
          <Link href="/admin/safety" className={textLink}>
            Back to the safety queue
          </Link>
          <Link href={`/admin/members/${row.data.user_id}`} className={textLink}>
            The member&apos;s page
          </Link>
          {incident.other ? (
            <Link href={`/admin/members/${incident.other.id}`} className={textLink}>
              The other person&apos;s page
            </Link>
          ) : null}
        </p>
      </div>
    );
  }

  const { reporter, date } = item;
  const other = date?.other ?? null;
  let theirs: CheckinRow | undefined;
  if (date && other) {
    const seen = await supabase
      .from("date_checkins")
      .select("id, date_id, user_id, due_at, answered_at, answer")
      .eq("date_id", date.date_id)
      .eq("user_id", other.id)
      .eq("outside_window", false);
    if (seen.error) throw new Error(`date_checkins failed: ${seen.error.code}`);
    theirs = seen.data[0];
  }

  const open = isOpen(item);
  const emergency = config?.emergency_number || "112";
  const mine = item.assigned_to === viewer.userId;
  const holders = await getSafetyHolders();
  const notice = safetyNotice(done);
  const problem = safetyError(code);

  return (
    <div className="space-y-8">
      <AutoRefresh seconds={30} />
      <div className="space-y-3">
        <Link href="/admin/safety" className={`${textLink} text-sm`}>
          Safety queue
        </Link>
        <PageHead context={`Incident · ${name(reporter)}`} title={categoryWords(item.category)} />
        <div className="flex flex-wrap items-center gap-2">
          <Badge tone={item.priority === "p0" ? "urgent" : "warn"}>{priorityWords(item.priority)}</Badge>
          {open && item.overdue ? <Badge tone="urgent">Past its time</Badge> : null}
          {!open ? <Badge>Answered late</Badge> : null}
          {item.assigned_to ? (
            <Badge tone="strong">{holderWords(item, viewer.userId, holders)}</Badge>
          ) : null}
          <span className="text-xs text-ink2">
            Opened {waitingFor(item.opened_at)} ago{open ? ` · ${dueWords(item.respond_by)}` : ""}
          </span>
        </div>
      </div>

      {notice ? <Notice>{notice}</Notice> : null}
      {problem ? <ErrorNotice>{problem}</ErrorNotice> : null}

      <p className="border-y border-t-danger border-b-hairline py-3 text-sm font-medium text-danger">
        Call {name(reporter)} now. Never contact the other person first. If you think they are in
        danger, call {emergency} and give the address below.
      </p>

      <div className="flex flex-wrap gap-2">
        {reporter?.phone_e164 ? (
          <a href={telUrl(reporter.phone_e164)} className={button.primary}>
            Call {name(reporter)} {reporter.phone_e164}
          </a>
        ) : null}
        <a href={telUrl(emergency)} className={button.danger}>
          Call {emergency}
        </a>
        {mine ? null : (
          <form action={claimIncident}>
            <input type="hidden" name="checkin_id" value={item.id} />
            {item.assigned_to ? <input type="hidden" name="take_over" value="yes" /> : null}
            <SubmitButton className={button.quiet}>
              {item.assigned_to ? "Take it over" : "I'm on it: stop the alerts"}
            </SubmitButton>
          </form>
        )}
      </div>
      {item.assigned_to && !mine ? (
        <p className="text-sm">
          A colleague has taken this on. Take it over only if they can&apos;t be reached.
        </p>
      ) : null}

      <section aria-labelledby="happened" className="space-y-2">
        <h2 id="happened" className={heading}>
          What happened
        </h2>
        <p>{happened(item, row.data)}</p>
        {row.data?.answer ? <p>{answered(row.data)}</p> : null}
        {item.details ? <p>{item.details}</p> : null}
        {reporter ? (
          <p className="text-sm">
            <Link href={`/admin/members/${reporter.id}`} className={textLink}>
              {name(reporter)}&apos;s member page
            </Link>
          </p>
        ) : null}
      </section>

      {date ? (
        <section aria-labelledby="where" className="space-y-2">
          <h2 id="where" className={heading}>
            Where they are meant to be
          </h2>
          <p className="font-serif text-[24px] leading-tight">{date.venue_name}</p>
          <p>{date.venue_address}</p>
          <p className="text-sm">
            {startsWords(date.starts_at)} {formatDateTime(date.starts_at)} (India time)
          </p>
          {date.status === "cancelled" ? (
            <p className="text-sm font-medium">This date has been cancelled.</p>
          ) : null}
          <p className="text-sm">
            {date.share_link_active
              ? "They are sharing this date with someone they trust, who may call you."
              : "Not being shared with a trusted contact."}
          </p>
          <p>
            <a
              href={mapsUrl(date.venue_name, date.venue_address)}
              target="_blank"
              rel="noreferrer noopener"
              className={`${textLink} inline-flex min-h-11 items-center text-sm side:min-h-9`}
            >
              Open in a map
            </a>
          </p>
        </section>
      ) : null}

      {other ? (
        <section aria-labelledby="other" className="space-y-2">
          <h2 id="other" className={heading}>
            The other person
          </h2>
          <p className="text-sm">
            {name(other)}. {answered(theirs)}
          </p>
          <p className="text-sm">
            Don&apos;t contact them before you have spoken to {name(reporter)}.{" "}
            <Link href={`/admin/members/${other.id}`} className={textLink}>
              Their member page
            </Link>
          </p>
        </section>
      ) : null}

      <section aria-labelledby="close" className="space-y-3">
        <h2 id="close" className={heading}>
          Close the incident
        </h2>
        <p className="max-w-prose text-sm">
          Closing takes it off the queue and stops the alerts, whichever you choose. If you are still
          trying to reach them, leave it open.
        </p>
        <ActionForm action={resolveCheckin} className="max-w-xl">
          <input type="hidden" name="checkin_id" value={item.id} />
          <fieldset className="space-y-1">
            <legend className={labelText}>How it ended</legend>
            {checkinOutcomes.map((outcome) => (
              <label key={outcome.value} className="flex min-h-11 items-center gap-3 text-sm side:min-h-9">
                <input type="radio" name="outcome" value={outcome.value} required className="size-5 shrink-0 accent-ink" />
                {outcome.label}
              </label>
            ))}
          </fieldset>
          <div>
            <label htmlFor="note" className={labelText}>
              Note for the record
            </label>
            <textarea id="note" name="note" required minLength={5} maxLength={500} className={`${input} min-h-24`} />
          </div>
          <SubmitButton className={button.primary}>Close incident</SubmitButton>
        </ActionForm>
      </section>
    </div>
  );
}
