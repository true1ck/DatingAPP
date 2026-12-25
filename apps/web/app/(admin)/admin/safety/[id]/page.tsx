import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import type { ReactNode } from "react";
import { ActionForm } from "@/components/action-form";
import { Badge } from "@/components/badge";
import { button, input, textLink } from "@/components/button";
import { CancelEventForm } from "@/components/cancel-event-form";
import { ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { PrivatePhoto } from "@/components/private-photo";
import { RefundList } from "@/components/refund-list";
import { CancelDateForm, CloseUnderageForm, labelText, ReasonForm, RefundForm } from "@/components/staff-forms";
import { SubmitButton } from "@/components/submit-button";
import { paymentStateWords, type Payment } from "@/lib/admin/payments";
import { cafeWords, type CafeRecord } from "@/lib/admin/cafe";
import { cityName } from "@/lib/admin/cities";
import { signedPhotoUrls } from "@/lib/admin/photos";
import {
  actionEffect,
  canReopen,
  categoryWords,
  dateStateWords,
  dueWords,
  eventStateWords,
  goneWords,
  holderWords,
  isOpen,
  mapsUrl,
  noShowDecision,
  priorityWords,
  reportActions,
  reportReference,
  resolutionWords,
  safetyError,
  safetyNotice,
  statusWords,
  telUrl,
  type CheckinRow,
  type Feedback,
  type ReportDetail,
  saidWords,
} from "@/lib/admin/safety";
import { indianDate } from "@/lib/admin/verification";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { eventWhen } from "@/lib/events";
import { formatDateTime, rupees, waitingFor, words } from "@/lib/format";
import { hasRole, moneyRoles, ownerOnly, safetyRoles } from "@/lib/roles";
import { getCities } from "@/lib/rpc/cities";
import { getSafetyHolders } from "@/lib/rpc/safety";
import { createClient } from "@/lib/supabase/server";
import { claimReport, decideNoShow, reopenReport, reportAction, updateReport } from "../actions";

export const metadata: Metadata = { title: "Report" };

const name = (person: { first_name: string | null } | null) => person?.first_name || "Unnamed";

function Section({ id, title, children }: { id: string; title: string; children: ReactNode }) {
  return (
    <section aria-labelledby={id} className="space-y-3">
      <h2 id={id} className="border-b border-ink pb-1 font-serif text-[28px] leading-tight">
        {title}
      </h2>
      {children}
    </section>
  );
}

function Who({
  title,
  person,
  absent = "That account is gone.",
  children,
}: {
  title: string;
  person: { id: string; first_name: string | null } | null;
  /** What to say when there is nobody to name. */
  absent?: ReactNode;
  children?: ReactNode;
}) {
  return (
    <div className="min-w-0 space-y-1">
      <h3 className="text-xs font-medium text-ink2">{title}</h3>
      {person ? (
        <>
          <p className="font-serif text-[24px] leading-tight">{name(person)}</p>
          {children}
          <p>
            <Link href={`/admin/members/${person.id}`} className={`${textLink} inline-flex min-h-11 items-center text-sm side:min-h-9`}>
              {name(person)}&apos;s member page
            </Link>
          </p>
        </>
      ) : (
        <p className="text-sm break-words">{absent}</p>
      )}
    </div>
  );
}

const priorities = ["p0", "p1", "p2"] as const;

/** What one of the two paid for the date, what has gone back, and the way to give it back. */
function Paid({
  person,
  payments,
  reportId,
  mayRefund,
}: {
  person: { id: string; first_name: string | null };
  payments: Payment[];
  reportId: string;
  mayRefund: boolean;
}) {
  const own = payments.filter((p) => p.user?.id === person.id);
  if (own.length === 0) return <p className="text-sm">{name(person)} paid nothing for this date.</p>;
  return (
    <>
      {own.map((payment) => (
        <div key={payment.payment_id} className="max-w-xl text-sm">
          <p>
            {name(person)} paid {rupees(payment.amount_paise)} on {formatDateTime(payment.created_at)} (
            {paymentStateWords(payment).toLowerCase()};{" "}
            {payment.refundable_paise > 0
              ? `${rupees(payment.refundable_paise)} can be refunded`
              : "nothing left to refund"}
            ).
          </p>
          <RefundList refunds={payment.refunds} />
          {payment.refundable_paise === 0 ? null : mayRefund ? (
            <RefundForm
              paymentId={payment.payment_id}
              paid={payment.amount_paise}
              refundablePaise={payment.refundable_paise}
              fields={{ report_id: reportId }}
            />
          ) : (
            <p>An owner or a support person can refund it from this page.</p>
          )}
        </div>
      ))}
    </>
  );
}

/** Both sides of a date, for deciding who turned up. */
function WhoTurnedUp({
  report,
  feedback,
  checkins,
  payments,
  mayRefund,
  cafe,
}: {
  report: ReportDetail;
  feedback: Feedback[];
  checkins: CheckinRow[];
  payments: Payment[];
  mayRefund: boolean;
  cafe: CafeRecord[];
}) {
  const people = [report.reporter, report.reported].filter((p) => p !== null);
  return (
    <div className="grid gap-4 wide:grid-cols-2">
      {people.map((person) => {
        const said = feedback.find((f) => f.user_id === person.id);
        const checkin = checkins.find((c) => c.user_id === person.id);
        return (
          <div key={person.id} className="space-y-1 text-sm">
            <h3 className="font-serif text-[22px] leading-tight">{name(person)}</h3>
            <p>
              {checkin?.answer
                ? `Checked in "${words(checkin.answer)}" on ${formatDateTime(checkin.answered_at!)}.`
                : "Did not check in."}
            </p>
            {report.date ? <p>{cafeWords(cafe, report.date.date_id, person.id, name(person))}</p> : null}
            {said ? (
              <>
                <p>
                  {saidWords(said)} ({formatDateTime(said.created_at)}).
                </p>
                {said.comment ? <p className="break-words whitespace-pre-wrap">“{said.comment}”</p> : null}
              </>
            ) : (
              <p>Gave no feedback.</p>
            )}
            <Paid
              person={person}
              payments={payments}
              reportId={report.id}
              mayRefund={mayRefund}
            />
          </div>
        );
      })}
    </div>
  );
}

export default async function ReportPage({ params, searchParams }: PageProps<"/admin/safety/[id]">) {
  const viewer = await requireStaff(safetyRoles);
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const { done, error: code, refunded } = await searchParams;
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_report", { report_id: id });
  if (error) {
    return (
      <div className="space-y-4">
        <ErrorNotice>{safetyError(rpcCode(error))}</ErrorNotice>
        <Link href="/admin/safety" className={textLink}>
          Back to the safety queue
        </Link>
      </div>
    );
  }
  const report = data as unknown as ReportDetail;
  const { reporter, reported, date } = report;
  const open = isOpen(report);
  const dispute = report.category === "no_show";
  const deciding =
    open && (report.no_show?.outcome === "disputed" || report.no_show?.outcome === "penalty");
  const photos = report.evidence.profile.photos ?? [];
  const urls = await signedPhotoUrls(photos);

  let feedback: Feedback[] = [];
  let checkins: CheckinRow[] = [];
  let cafe: CafeRecord[] = [];
  if (dispute && date) {
    const [said, seen, venue] = await Promise.all([
      supabase
        .from("feedback")
        .select("user_id, showed_up, was_there, meet_again, matched_profile, felt_safe, comment, created_at")
        .eq("date_id", date.date_id),
      supabase
        .from("date_checkins")
        .select("id, date_id, user_id, due_at, answered_at, answer")
        .eq("date_id", date.date_id)
        // A call for help at another time is its own incident.
        .eq("outside_window", false),
      supabase.rpc("admin_cafe_attendance", { date_ids: [date.date_id] }),
    ]);
    if (said.error) throw new Error(`feedback failed: ${said.error.code}`);
    if (seen.error) throw new Error(`date_checkins failed: ${seen.error.code}`);
    if (venue.error) throw new Error(`admin_cafe_attendance failed: ${venue.error.code}`);
    feedback = said.data;
    checkins = seen.data;
    cafe = venue.data as unknown as CafeRecord[];
  }

  // What each of the two actually paid for this date, with its refunds.
  const datePayments: Payment[] = [];
  if (date) {
    for (const person of [reporter, reported]) {
      if (!person) continue;
      const paid = await supabase.rpc("admin_member_payments", { user_id: person.id });
      if (paid.error) throw new Error(`admin_member_payments failed: ${paid.error.code}`);
      datePayments.push(
        ...(paid.data as unknown as Payment[]).filter(
          (p) =>
            p.date_id === date.date_id &&
            ["captured", "partially_refunded", "refunded"].includes(p.status),
        ),
      );
    }
  }

  // For a report no member made: whom the messages or the note were written to.
  const writtenTo = report.other_person ?? null;
  const staffRaised = report.raised_by_staff ?? null;
  const speaker = (senderId: string) => {
    const who = [reporter, reported, writtenTo].find((person) => person?.id === senderId);
    return who ? name(who) : "Someone";
  };
  const claimantRefundable = dispute && date
    ? datePayments
        .filter((p) => p.user?.id === report.no_show?.claimant_id)
        .reduce((sum, p) => sum + p.refundable_paise, 0)
    : undefined;
  const decision = noShowDecision(report, claimantRefundable);
  const withWrittenTo = report.other_dates.some((d) => d.with.id === writtenTo?.id);
  const holders = await getSafetyHolders();
  const notice = safetyNotice(done, refunded);
  const problem = safetyError(code);
  const profile = report.evidence.profile;
  const cities = await getCities();
  const about = [profile.age, profile.gender, cityName(cities, profile.city_code)].filter(Boolean);
  const work = [profile.job_title, profile.company, profile.education].filter(Boolean);
  const mayRefund = hasRole(viewer.roles, moneyRoles);
  let closeAsUnderage: ReactNode = null;
  if (open && reported) {
    const config = await supabase.rpc("get_public_config");
    if (config.error) throw new Error(`get_public_config failed: ${config.error.code}`);
    closeAsUnderage = (
      <CloseUnderageForm
        userId={reported.id}
        reportId={report.id}
        minAge={(config.data as { min_join_age: number }).min_join_age}
        today={indianDate()}
      />
    );
  }
  const underageFirst = report.category === "underage";
  const toRefund = report.date_payments.some((p) => p.refundable_paise > 0);
  const paidBy = [reporter, reported].filter((person) => person !== null);

  return (
    <div className="space-y-8">
      <div className="space-y-3">
        <Link href="/admin/safety" className={`${textLink} text-sm`}>
          Safety queue
        </Link>
        <PageHead context={`Report ${reportReference(report.id)}`} title={categoryWords(report.category)} />
        <div className="flex flex-wrap items-center gap-2">
          <Badge tone={report.priority === "p0" ? "urgent" : report.priority === "p1" ? "warn" : "quiet"}>
            {priorityWords(report.priority)}
          </Badge>
          <Badge tone="strong">{statusWords(report.status)}</Badge>
          {open && report.overdue ? <Badge tone="urgent">Past its time</Badge> : null}
          {open && report.waiting_since ? (
            <Badge tone="warn">Waiting since {formatDateTime(report.waiting_since)}</Badge>
          ) : null}
          <span className="text-xs text-ink2">
            Opened {waitingFor(report.opened_at)} ago
            {open ? ` · ${dueWords(report.respond_by)}` : ""}
            {report.status === "in_review"
              ? ` · ${holderWords(report, viewer.userId, holders).replace(/^You/, "you")}`
              : ""}
          </span>
        </div>
        <p className="text-xs text-ink2">Opening a report is recorded.</p>
      </div>

      {notice ? <Notice>{notice}</Notice> : null}
      {problem ? <ErrorNotice>{problem}</ErrorNotice> : null}

      {open && report.priority === "p0" ? (
        <p className="border-y border-t-danger border-b-hairline py-3 text-sm font-medium text-danger">
          {reporter
            ? "Urgent. Call the person who raised this. Never contact the other person first."
            : staffRaised
              ? "Urgent. A reviewer raised this, so there is no member to ring back: read what they wrote and decide now."
              : report.by_member
                ? "Urgent. The member who raised this has erased their account: read what they wrote and decide now."
                : "Urgent. Nobody raised this by hand: read what is kept below and decide now."}{" "}
          If someone is in danger, call 112.
        </p>
      ) : null}

      {open ? (
        <div className="flex flex-wrap gap-2">
          {reporter?.phone_e164 ? (
            <a href={telUrl(reporter.phone_e164)} className={button.primary}>
              Call {name(reporter)} {reporter.phone_e164}
            </a>
          ) : null}
          {writtenTo?.phone_e164 ? (
            <a href={telUrl(writtenTo.phone_e164)} className={button.quiet}>
              Call {name(writtenTo)} {writtenTo.phone_e164}
            </a>
          ) : null}
          {report.status === "open" ? (
            <form action={claimReport}>
              <input type="hidden" name="report_id" value={report.id} />
              <SubmitButton className={button.quiet}>I&apos;m on it</SubmitButton>
            </form>
          ) : null}
          <a href="#decide" className={button.quiet}>
            Go to the decision
          </a>
        </div>
      ) : null}

      <Section id="said" title={staffRaised ? "What the reviewer wrote" : "What they said"}>
        <p className="max-w-prose break-words whitespace-pre-wrap">
          {report.details ?? "No description was written."}
        </p>
      </Section>

      <Section id="people" title="People">
        <div className="grid gap-4 wide:grid-cols-2">
          <Who
            title="Raised by"
            person={reporter}
            absent={
              staffRaised ? (
                <>
                  A reviewer:{" "}
                  {staffRaised.by ? (
                    <a href={`mailto:${staffRaised.by}`} className={textLink}>
                      {staffRaised.by}
                    </a>
                  ) : (
                    "no longer staff"
                  )}
                  , {formatDateTime(staffRaised.at)}. Ask them what they saw.
                </>
              ) : report.by_member ? (
                "A member whose account has since been erased."
              ) : (
                "Raised automatically."
              )
            }
          >
            {reporter?.phone_e164 ? <p className="text-sm">{reporter.phone_e164}</p> : null}
          </Who>
          <Who title="About" person={reported} absent={goneWords(report.resolution)}>
            <p className="text-sm">
              {reported?.open_reports} open report{reported?.open_reports === 1 ? "" : "s"} about them
            </p>
          </Who>
          {writtenTo ? (
            <Who title="Written to (not the one reported)" person={writtenTo}>
              {writtenTo.phone_e164 ? <p className="text-sm">{writtenTo.phone_e164}</p> : null}
            </Who>
          ) : null}
        </div>
      </Section>

      {date ? (
        <Section id="date" title="The date">
          <p>
            {date.venue_name}, {date.venue_address} · {formatDateTime(date.starts_at)}
          </p>
          <p className="font-medium">{dateStateWords(date, report.opened_at)}</p>
          <p className="text-sm">
            {date.share_link_active
              ? "The person who raised this is sharing the date with someone they trust."
              : "Not being shared with a trusted contact."}{" "}
            <a href={mapsUrl(date.venue_name, date.venue_address)} target="_blank" rel="noreferrer noopener" className={textLink}>
              Map
            </a>
          </p>
          {dispute
            ? null
            : paidBy.map((person) => (
                <Paid
                  key={person.id}
                  person={person}
                  payments={datePayments}
                  reportId={report.id}
                  mayRefund={mayRefund}
                />
              ))}
        </Section>
      ) : null}

      {report.event ? (
        <Section id="event" title="The event">
          <p className="font-serif text-[24px] leading-tight break-words">{report.event.title}</p>
          <p className="text-sm">
            {eventWhen(report.event.starts_at, report.event.ends_at)} · {report.event.venue_name} ·{" "}
            {cityName(cities, report.event.city_code)}
          </p>
          <p className="text-sm">
            By{" "}
            {hasRole(viewer.roles, ownerOnly) ? (
              <Link href={`/admin/partners/${report.event.host.id}`} className={textLink}>
                {report.event.host.name}
              </Link>
            ) : (
              report.event.host.name
            )}{" "}
            · {report.event.going} going · {eventStateWords(report.event.status)}
          </p>
          {report.event.status === "live" ? (
            <div className="max-w-xl">
              <CancelEventForm eventId={report.event.event_id} reportId={report.id} />
            </div>
          ) : null}
        </Section>
      ) : null}

      {report.other_dates.length > 0 && reported ? (
        <Section
          id="upcoming"
          // Where nobody raised it, one of these may be with the person it was written to.
          title={`${name(reported)}'s ${withWrittenTo ? "dates" : "other dates"} to come`}
        >
          <p className="max-w-prose text-sm">
            {withWrittenTo
              ? `These are still on, and one is with ${name(writtenTo)}, whom these messages were written to.`
              : "These are with other people and are still on."}{" "}
            Decide whether each should go ahead.
          </p>
          <ul>
            {report.other_dates.map((other) => (
              <li key={other.date_id} className="border-b border-hairline py-2 [&>details]:border-b-0">
                <p className="text-sm">
                  {other.starts_at ? `${formatDateTime(other.starts_at)} · ${other.venue_name}` : "No time yet"}{" "}
                  · with{" "}
                  <Link href={`/admin/members/${other.with.id}`} className={textLink}>
                    {name(other.with)}
                  </Link>{" "}
                  · {other.status === "pending_slot" ? "waiting for a new time" : words(other.status)}
                </p>
                {other.status === "pending_slot" && report.reported_held ? (
                  <p className="text-sm text-ink2">
                    No time can be booked while {name(reported)} is held. Cancel it if it should not
                    go ahead.
                  </p>
                ) : null}
                <CancelDateForm dateId={other.date_id} fields={{ report_id: report.id }} />
              </li>
            ))}
          </ul>
        </Section>
      ) : null}

      {dispute ? (
        <Section id="turned-up" title="Who turned up">
          <p className="max-w-prose text-sm">
            {report.no_show?.outcome === "penalty"
              ? decision.applied
              : report.no_show?.outcome === "upheld"
                ? "Staff upheld the claim."
                : report.no_show?.outcome === "lifted"
                  ? "Staff lifted the claim: nobody is penalised."
                  : "They disagree about who came, so no penalty or refund has been applied on its own."}{" "}
            {report.no_show ? decision.claim : null}
          </p>
          <WhoTurnedUp
            report={report}
            feedback={feedback}
            checkins={checkins}
            payments={datePayments}
            mayRefund={mayRefund}
            cafe={cafe}
          />
          {deciding ? (
            <div className="max-w-xl">
              <p className="text-sm">
                Decide the claim once you have heard both. Either way the report closes and both are
                told.
              </p>
              <ReasonForm
                id="uphold-note"
                summary={decision.upholdSummary}
                effect={decision.upholdEffect}
                label="Note for the record"
                confirm="Uphold the claim"
                danger
                fields={{ report_id: report.id, decision: "uphold" }}
                action={decideNoShow}
              />
              <ReasonForm
                id="lift-note"
                summary="Lift: don't penalise anyone"
                effect={decision.liftEffect}
                label="Note for the record"
                confirm="Lift the claim"
                fields={{ report_id: report.id, decision: "lift" }}
                action={decideNoShow}
              />
            </div>
          ) : null}
        </Section>
      ) : null}

      {open || report.notes.length > 0 ? (
        <Section id="notes" title="Notes">
          {report.notes.length > 0 ? (
            <ol className="max-w-prose space-y-3 border-l border-hairline pl-3">
              {report.notes.map((entry) => (
                <li key={entry.at}>
                  <p className="text-xs text-ink2">
                    {entry.by ?? "A former staff member"} · {formatDateTime(entry.at)}
                  </p>
                  <p className="break-words whitespace-pre-wrap">{entry.text}</p>
                </li>
              ))}
            </ol>
          ) : (
            <p className="text-sm text-ink2">Nothing written yet.</p>
          )}
          {open ? (
            <div className="max-w-xl">
              <ActionForm
                // Starts clean once something has been saved.
                key={`${report.notes.length}:${report.priority}:${report.waiting_since ?? ""}`}
                action={updateReport}
                summary="Add a note, change the priority or mark it waiting"
                className="space-y-3"
              >
                <input type="hidden" name="report_id" value={report.id} />
                <div>
                  <label htmlFor="update-note" className={labelText}>
                    What happened (only staff see it)
                  </label>
                  <textarea
                    id="update-note"
                    name="note"
                    maxLength={1000}
                    className={`${input} min-h-20 side:min-h-20`}
                  />
                </div>
                <div>
                  <label htmlFor="update-priority" className={labelText}>
                    Priority (say why if you change it)
                  </label>
                  <select
                    id="update-priority"
                    name="priority"
                    defaultValue={report.priority}
                    className={input}
                  >
                    {priorities.map((priority) => (
                      <option key={priority} value={priority}>
                        {priorityWords(priority)}
                      </option>
                    ))}
                  </select>
                </div>
                <label className="flex min-h-11 items-center gap-3 text-sm side:min-h-9">
                  <input
                    type="checkbox"
                    name="waiting"
                    value="yes"
                    defaultChecked={report.waiting_since !== null}
                    className="size-5 shrink-0 accent-ink"
                  />
                  Waiting for someone else: a reply, a call back or the police
                </label>
                <SubmitButton className={button.quiet}>Save on the report</SubmitButton>
              </ActionForm>
            </div>
          ) : null}
        </Section>
      ) : null}

      {report.evidence.messages.length > 0 ? (
        <Section id="messages" title="Messages kept with this report">
          <p className="text-xs text-ink2">A copy from when it was reported, oldest first.</p>
          <ol className="max-w-prose space-y-3 border-l border-hairline pl-3">
            {report.evidence.messages.map((message) => (
              <li key={message.id}>
                <p className="text-xs text-ink2">
                  {speaker(message.sender_id)} · {formatDateTime(message.created_at)}
                  {message.held ? " · held, never delivered" : ""}
                  {message.deleted_at ? " · deleted afterwards" : ""}
                </p>
                <p className="break-words whitespace-pre-wrap">{message.body}</p>
              </li>
            ))}
          </ol>
        </Section>
      ) : null}

      {profile.first_name ? (
        <Section id="profile" title={`${profile.first_name}'s profile when reported`}>
          <p className="text-sm">
            {[...about, ...work].join(" · ")}
          </p>
          {urls.size > 0 ? (
            <div className="grid max-w-2xl grid-cols-2 gap-3 wide:grid-cols-4">
              {photos.map((path, i) =>
                urls.get(path) ? (
                  <PrivatePhoto key={path} src={urls.get(path)} alt={`Photo ${i + 1} of ${profile.first_name}`} />
                ) : null,
              )}
            </div>
          ) : null}
          {photos.length > urls.size ? (
            <p className="text-xs text-ink2">
              {photos.length - urls.size} photo{photos.length - urls.size === 1 ? " is" : "s are"} no
              longer stored.
            </p>
          ) : null}
          <dl className="max-w-prose space-y-2">
            {(profile.prompts ?? []).map((prompt) => (
              <div key={prompt.question}>
                <dt className="text-xs text-ink2">{prompt.question}</dt>
                <dd className="break-words">{prompt.answer}</dd>
              </div>
            ))}
          </dl>
        </Section>
      ) : null}

      {report.history.length > 0 ? (
        <Section id="history" title="Other reports about them">
          <ul>
            {report.history.map((other) => (
              <li key={other.id} className="border-b border-hairline py-2 text-sm">
                <Link href={`/admin/safety/${other.id}`} className={textLink}>
                  {categoryWords(other.category)}, {formatDateTime(other.created_at)}
                </Link>{" "}
                · {statusWords(other.status)}
                {other.resolution ? (
                  <span className="block text-ink2">{resolutionWords(other.resolution)}</span>
                ) : null}
              </li>
            ))}
          </ul>
        </Section>
      ) : null}

      <div id="decide" className="scroll-mt-4">
        <Section id="decide-title" title="Decision">
          {open ? (
            <>
              <p className="max-w-prose text-sm">
                Each choice closes the report. While a P0 or P1 report is open, the member is usually
                kept out of new introductions and bookings; closing it ends that.
                {deciding
                  ? " For who turned up, decide the claim above; use these only for how someone behaved."
                  : toRefund
                    ? " Refund first if money should go back."
                    : ""}
              </p>
              <div className="max-w-xl">
                {underageFirst ? closeAsUnderage : null}
                {reportActions
                  .filter((a) => a.action === "dismiss" || reported)
                  .map((a) => (
                    <ReasonForm
                      key={a.action}
                      id={`${a.action}-note`}
                      summary={a.heading}
                      effect={actionEffect(a, report)}
                      label="Note for the record"
                      confirm={a.confirm}
                      danger={a.action === "suspend" || a.action === "ban"}
                      fields={{ report_id: report.id, action: a.action }}
                      action={reportAction}
                    />
                  ))}
                {underageFirst ? null : closeAsUnderage}
              </div>
            </>
          ) : (
            <>
              <p>
                {statusWords(report.status)}.
                {report.resolution ? (
                  <span className="block break-words">{resolutionWords(report.resolution)}</span>
                ) : null}
                {report.closed ? (
                  <span className="block text-sm text-ink2">
                    By {report.closed.by ?? "a former staff member"},{" "}
                    {formatDateTime(report.closed.at)}.
                  </span>
                ) : null}
              </p>
              {canReopen(report) ? (
                <div className="max-w-xl">
                  <ReasonForm
                    id="reopen-report-note"
                    summary="Reopen this report"
                    effect="It goes back to the queue as yours, for a new decision. A warning already sent stays sent; a suspension or ban stays until you lift it on their member page."
                    label="Why"
                    confirm="Reopen the report"
                    fields={{ report_id: report.id }}
                    action={reopenReport}
                  />
                </div>
              ) : null}
            </>
          )}
        </Section>
      </div>
    </div>
  );
}
