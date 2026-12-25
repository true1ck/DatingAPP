import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import type { ReactNode } from "react";
import { Badge } from "@/components/badge";
import { input, textLink } from "@/components/button";
import { ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { PatternInput } from "@/components/pattern-input";
import { PrivatePhoto } from "@/components/private-photo";
import { RefundList } from "@/components/refund-list";
import { IncidentSummary } from "@/components/incident-summary";
import { MemberStandingSection } from "@/components/member-standing";
import { CancelDateForm, CloseUnderageForm, ReasonForm, RefundForm } from "@/components/staff-forms";
import { SupportThread } from "@/components/support-thread";
import {
  actorWords,
  appShowsMessages,
  auditNote,
  auditWords,
  cancelledWords,
  canLift,
  datesLostWords,
  entryDate,
  erasureWaits,
  goneWords,
  exportEffect,
  isBanned,
  isToCome,
  memberError,
  memberNotice,
  noShowWords,
  shownState,
  stateWords,
  type IdentityRecord,
  type MemberDetail,
  type MemberReport,
} from "@/lib/admin/members";
import { paymentStateWords, type Payment } from "@/lib/admin/payments";
import { cafeWords, type CafeRecord } from "@/lib/admin/cafe";
import { cityName } from "@/lib/admin/cities";
import { signedPhotoUrls } from "@/lib/admin/photos";
import { intentWords } from "@/lib/admin/review";
import {
  categoryWords,
  priorityWords,
  resolutionWords,
  statusWords,
  telUrl,
} from "@/lib/admin/safety";
import type { StaffMember } from "@/lib/admin/staff";
import { topicWords } from "@/lib/admin/support";
import { indianDate } from "@/lib/admin/verification";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { formatDate, formatDateTime, rupees, words } from "@/lib/format";
import {
  hasRole,
  memberLookupRoles,
  moneyRoles,
  ownerOnly,
  privacyRoles,
  safetyRoles,
} from "@/lib/roles";
import { getCities } from "@/lib/rpc/cities";
import { createClient } from "@/lib/supabase/server";
import { eraseMember } from "../../data-requests/actions";
import {
  correctIdentity,
  banMember,
  deleteMember,
  liftPenalty,
  messageMember,
  reopenProfile,
  requestExport,
  suspendMember,
  unbanMember,
  unsuspendMember,
} from "../actions";

export const metadata: Metadata = { title: "Member" };

const name = (person: { first_name: string | null }) => person.first_name || "Unnamed";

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

function Facts({ items }: { items: [string, ReactNode][] }) {
  return (
    <dl className="grid gap-x-6 gap-y-2 text-sm wide:grid-cols-2">
      {items.map(([label, value]) => (
        <div key={label}>
          <dt className="text-xs text-ink2">{label}</dt>
          <dd className="break-words">{value}</dd>
        </div>
      ))}
    </dl>
  );
}

const nothing = <p className="text-sm text-ink2">None.</p>;

function Reports({
  title,
  reports,
  linked,
  withheld,
}: {
  title: string;
  reports: MemberReport[];
  linked: boolean;
  /** What to say instead, to a role that isn't told. */
  withheld?: string;
}) {
  return (
    <div className="space-y-1">
      <h3 className="text-xs font-medium text-ink2">{title}</h3>
      {withheld ? (
        <p className="text-sm text-ink2">{withheld}</p>
      ) : reports.length === 0 ? (
        nothing
      ) : (
        <ul>
          {reports.map((report) => (
            <li key={report.id} className="border-b border-hairline py-2 text-sm">
              {linked ? (
                <Link href={`/admin/safety/${report.id}`} className={textLink}>
                  {categoryWords(report.category)}
                </Link>
              ) : (
                categoryWords(report.category)
              )}{" "}
              · {priorityWords(report.priority)} · {statusWords(report.status)}
              {report.created_at ? ` · ${formatDateTime(report.created_at)}` : ""}
              {report.resolution ? (
                <span className="block text-ink2">{resolutionWords(report.resolution)}</span>
              ) : null}
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}

const fieldLabel = "mb-1 block text-xs font-medium text-ink2";

async function Identity({ userId }: { userId: string }) {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_identity", { user_id: userId });
  if (error) return <ErrorNotice>{memberError(rpcCode(error))}</ErrorNotice>;
  const record = data as unknown as IdentityRecord | null;
  if (!record) return <p className="text-sm text-ink2">No passed identity check.</p>;
  return (
    <div className="max-w-xl space-y-3">
      <p className="text-sm break-words">
        Born {record.dob ? formatDate(record.dob) : "not recorded"} {record.dob?.slice(0, 4)} ·{" "}
        {record.legal_name ?? "no name recorded"} ·{" "}
        {record.doc_gender ? words(record.doc_gender) : "no gender on the ID"}
        {record.doc_last4 ? ` · ID ending ${record.doc_last4}` : ""}
      </p>
      <ReasonForm
        id="identity-note"
        summary="Correct a mistake"
        effect="For a typo made on the call, not a new document. It can't make someone under age. The change is logged."
        label="What was wrong"
        confirm="Save the correction"
        fields={{ user_id: userId }}
        action={correctIdentity}
      >
        <div>
          <label htmlFor="identity-dob" className={fieldLabel}>
            Date of birth on the ID
          </label>
          <input
            id="identity-dob"
            name="dob"
            type="date"
            required
            defaultValue={record.dob ?? ""}
            className={input}
          />
        </div>
        <div>
          <label htmlFor="identity-name" className={fieldLabel}>
            Name on the ID (leave empty if none was recorded)
          </label>
          <PatternInput
            id="identity-name"
            name="legal_name"
            minLength={2}
            maxLength={100}
            pattern="[^0-9]*"
            message="A name has no digits. Never write an ID number here."
            defaultValue={record.legal_name ?? ""}
            className={input}
          />
        </div>
        <div>
          <label htmlFor="identity-gender" className={fieldLabel}>
            Gender on the ID
          </label>
          <select
            id="identity-gender"
            name="doc_gender"
            defaultValue={record.doc_gender ?? ""}
            className={input}
          >
            <option value="">Neither, or not shown</option>
            <option value="woman">Woman</option>
            <option value="man">Man</option>
          </select>
        </div>
      </ReasonForm>
    </div>
  );
}

export default async function MemberPage({ params, searchParams }: PageProps<"/admin/members/[id]">) {
  const viewer = await requireStaff(memberLookupRoles);
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const { done, identity } = await searchParams;
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_member", { user_id: id });
  if (error) {
    return (
      <div className="space-y-4">
        <ErrorNotice>{memberError(rpcCode(error))}</ErrorNotice>
        <Link href="/admin/members" className={textLink}>
          Back to search
        </Link>
      </div>
    );
  }
  const member = data as unknown as MemberDetail;
  const { profile, account, verification } = member;
  // With each payment's refunds, so "where is my money" is answered from here.
  const paid = await supabase.rpc("admin_member_payments", { user_id: id });
  if (paid.error) throw new Error(`admin_member_payments failed: ${paid.error.code}`);
  const payments = paid.data as unknown as Payment[];
  const cities = await getCities();
  // Beside each no-show, what the café saw.
  let cafe: CafeRecord[] = [];
  if (member.no_shows.length > 0) {
    const said = await supabase.rpc("admin_cafe_attendance", {
      date_ids: member.no_shows.map((claim) => claim.date_id),
    });
    if (said.error) throw new Error(`admin_cafe_attendance failed: ${said.error.code}`);
    cafe = said.data as unknown as CafeRecord[];
  }

  const safety = hasRole(viewer.roles, safetyRoles);
  const money = hasRole(viewer.roles, moneyRoles);
  const seesAllSupport = hasRole(viewer.roles, ["owner", "support"]);
  const privacy = hasRole(viewer.roles, privacyRoles);
  // Who the storage policy lets see members' photos.
  const seesPhotos = hasRole(viewer.roles, ["owner", "reviewer", "safety"]);
  const banned = isBanned(account);
  const gone = account.state === "deleted";
  const suspended = account.suspended_at !== null && !banned;
  const refused = account.rejected_final_at !== null && account.state === "rejected";
  const urls = seesPhotos ? await signedPhotoUrls(profile.photos.map((p) => p.path)) : new Map();

  // Owners see who did what; others see "you" or "staff".
  const emails = new Map<string, string>();
  if (hasRole(viewer.roles, ownerOnly)) {
    const staff = await supabase.rpc("admin_staff");
    if (!staff.error) {
      for (const s of staff.data as unknown as StaffMember[]) {
        if (s.email) emails.set(s.user_id, s.email);
      }
    }
  }
  // Under age is found on an account that has been checked. A deleted one can
  // still be closed this way while it waits to be erased.
  const closable =
    safety && !banned && verification?.status === "passed" &&
    (!gone || (account.erase_after !== null && !account.erasing));
  let minAge = 21;
  if (closable) {
    const config = await supabase.rpc("get_public_config");
    if (config.error) throw new Error(`get_public_config failed: ${config.error.code}`);
    minAge = (config.data as { min_join_age: number }).min_join_age;
  }
  const underage = closable ? (
    <CloseUnderageForm userId={profile.id} minAge={minAge} today={indianDate()} />
  ) : null;
  const history = member.audit.filter((entry) => entry.action !== "member_viewed");

  const now = new Date().toISOString();
  const lost = datesLostWords(member.dates, new Date(now));

  const title = [profile.first_name || "No name yet", profile.age].filter(Boolean).join(", ");
  const notice = memberNotice(done);
  // Remounts the forms after something was done, so they come back folded and empty.
  const round = member.audit[0]?.at ?? "none";
  const fields = { user_id: profile.id };

  const exportForm = (
    <ReasonForm
      id="export-note"
      summary="Make a copy of their data"
      effect={exportEffect(account.state)}
      confirm="Make the copy"
      fields={fields}
      action={requestExport}
    />
  );

  return (
    <div className="space-y-8">
      <div className="space-y-3">
        <Link href="/admin/members" className={`${textLink} text-sm`}>
          Members
        </Link>
        <PageHead
          context={[
            cityName(cities, profile.city_code),
            // A ban is a state of its own; a suspension or refusal has its tag below.
            shownState({
              state: account.state,
              suspended,
              refused,
              closedUnderage: account.closed_underage,
            }),
          ]
            .filter(Boolean)
            .join(" · ")}
          title={title}
        />
        <div className="flex flex-wrap items-center gap-2">
          {banned ? <Badge tone="urgent">Banned</Badge> : null}
          {suspended ? <Badge tone="warn">Suspended</Badge> : null}
          {refused ? <Badge tone="warn">Profile refused</Badge> : null}
          {account.erase_after ? (
            <Badge tone="warn">
              {erasureWaits(account) ? "Erasure waiting" : `To be erased ${formatDate(account.erase_after)}`}
            </Badge>
          ) : null}
          {account.cooldown_until && account.cooldown_until > now ? (
            <Badge tone="warn">Introductions paused until {formatDate(account.cooldown_until)}</Badge>
          ) : null}
          {account.is_test ? <Badge>Test account</Badge> : null}
        </div>
        <p className="text-xs text-ink2">Opening a member&apos;s page is recorded.</p>
      </div>

      {notice ? <Notice>{notice}</Notice> : null}

      <Section id="account" title="Account">
        <Facts
          items={[
            [
              "Phone",
              account.phone_e164 ? (
                <a href={telUrl(account.phone_e164)} className={textLink}>
                  {account.phone_e164}
                </a>
              ) : (
                "None"
              ),
            ],
            ["Email", account.email ?? "None"],
            ["Joined", formatDateTime(account.created_at)],
            ["Last active", account.last_active_at ? formatDateTime(account.last_active_at) : "Never"],
            // One answer: "Active" beside a Suspended tag reads as two.
            [
              "State",
              suspended
                ? "Suspended"
                : refused
                  ? "Profile refused"
                  : stateWords(account.state, account.closed_underage),
            ],
            [
              "Reliability",
              <>
                {account.reliability ?? "Not set"}
                <span className="block text-xs text-ink2">
                  Starts at 1 and never goes below 0.5. Not turning up takes 0.2 off; cancelling
                  less than 6 hours ahead takes 0.15; leaving introductions unanswered takes 0.1.
                </span>
              </>,
            ],
            ...(refused && account.review_note
              ? ([["Why refused", account.review_note]] as [string, ReactNode][])
              : []),
            ...(account.suspend_reason || (!safety && (suspended || banned))
              ? ([
                  [
                    banned ? "Why banned" : "Why suspended",
                    account.suspend_reason ?? "The safety team has this. Ask them.",
                  ],
                ] as [string, ReactNode][])
              : []),
            [
              "Identity check",
              verification
                ? [
                    words(verification.status),
                    words(verification.provider),
                    verification.completed_at ? formatDate(verification.completed_at) : null,
                    verification.doc_last4 ? `ID ending ${verification.doc_last4}` : null,
                  ]
                    .filter(Boolean)
                    .join(" · ")
                : "Not started",
            ],
          ]}
        />
      </Section>

      {safety && !gone && !banned && verification?.status === "passed" ? (
        <Section id="identity" title="Identity on record">
          {identity === "1" ? (
            <Identity userId={profile.id} />
          ) : (
            // Asked for, not shown with the page: every look is logged.
            <p className="text-sm">
              <Link href={`/admin/members/${profile.id}?identity=1#identity`} className={textLink}>
                Show what the check recorded, or correct a mistake in it
              </Link>
            </p>
          )}
        </Section>
      ) : null}

      {safety ? (
        <MemberStandingSection
          userId={profile.id}
          askable={["approved", "active", "paused"].includes(account.state)}
        />
      ) : null}

      <Section id="do" title="What you can do">
        {gone ? (
          <div className="max-w-xl">
            {/* They can't sign in to ask for it, so this is the only way to a copy. */}
            <p className="text-sm">{goneWords(account)}</p>
            {privacy ? exportForm : null}
            {underage}
          </div>
        ) : (
          <div key={round} className="max-w-xl">
            {!banned ? (
              <ReasonForm
                id="message-text"
                summary="Send them a message"
                effect={
                  appShowsMessages(account.state)
                    ? "It arrives as a message from Mila, in the app and as a notification. It is kept in their history."
                    : "They haven't finished joining, and the app can't show them messages until they have. Phone them if it matters."
                }
                label="Message"
                name="text"
                confirm="Send message"
                fields={fields}
                action={messageMember}
              />
            ) : null}
            {safety && !banned && !suspended ? (
              <ReasonForm
                id="suspend-note"
                summary="Suspend"
                effect="They get no introductions, can't book and can't send messages until you lift it, and they are told. Dates already booked stay: cancel them below if they shouldn't go ahead."
                confirm="Suspend member"
                danger
                fields={fields}
                action={suspendMember}
              />
            ) : null}
            {safety && suspended ? (
              <ReasonForm
                id="unsuspend-note"
                summary="Lift the suspension"
                effect="They can be introduced, book and write again, and are told. Dates cancelled while they were suspended stay cancelled."
                confirm="Lift suspension"
                fields={fields}
                action={unsuspendMember}
              />
            ) : null}
            {safety && refused ? (
              <ReasonForm
                id="reopen-note"
                summary="Let them try again"
                effect="They are told, and can change their profile and send it in once more."
                confirm="Reopen the profile"
                fields={fields}
                action={reopenProfile}
              />
            ) : null}
            {safety && account.cooldown_until && account.cooldown_until > now ? (
              <ReasonForm
                id="lift-note"
                summary="Lift the pause on introductions"
                effect="They can be introduced again at once, and are told. What caused it stays on record: take a no-show back below if it was wrong. Dates already cancelled stay cancelled."
                confirm="Lift the pause"
                fields={fields}
                action={liftPenalty}
              />
            ) : null}
            {privacy ? exportForm : null}
            {privacy && !account.erase_after ? (
              <ReasonForm
                id="delete-note"
                summary="Delete their account"
                effect={`The same as if they had asked in the app: they are signed out now and erased after ${account.deletion_days} days. Until then they can take it back by signing in again. Use it when they ask and can't do it themselves. ${lost}`.trim()}
                confirm="Delete the account"
                danger
                fields={fields}
                action={deleteMember}
              />
            ) : null}
            {safety && !banned ? (
              <ReasonForm
                id="ban-note"
                summary="Ban"
                effect="Their upcoming dates are cancelled and the other people refunded, they are signed out, and their number can't sign in again. A ban can be lifted, but nothing cancelled comes back."
                confirm="Ban member"
                danger
                fields={fields}
                action={banMember}
              />
            ) : null}
            {underage}
            {safety && banned ? (
              <ReasonForm
                id="unban-note"
                summary="Lift the ban"
                effect="Their account returns to how it was and they can sign in again within about a minute. Cancelled dates and refunds don't come back."
                confirm="Lift ban"
                fields={fields}
                action={unbanMember}
              />
            ) : null}
          </div>
        )}
        {hasRole(viewer.roles, ownerOnly) && !account.erasing ? (
          <div className="max-w-xl">
            <ReasonForm
              id="erase-note"
              summary="Erase their data"
              effect={`The account is erased tonight: profile, photos, messages and answers. Payment and safety records stay without them. It can't be undone. ${lost}`.trim()}
              confirm="Erase their data"
              danger
              fields={fields}
              action={eraseMember}
            />
          </div>
        ) : null}
      </Section>

      <Section id="profile" title="Profile">
        <Facts
          items={[
            ["Gender", profile.gender ?? "Not set"],
            ["Area", profile.area ?? "Not set"],
            ["Looking for", profile.intent ? intentWords(profile.intent) : "Not set"],
            ["Work", [profile.job_title, profile.company].filter(Boolean).join(", ") || "Not set"],
            ["Education", profile.education ?? "Not set"],
          ]}
        />
        {profile.photos.length === 0 ? null : seesPhotos ? (
          <div className="grid max-w-2xl grid-cols-2 gap-3 wide:grid-cols-4">
            {profile.photos.map((photo, i) => (
              <figure key={photo.path}>
                <PrivatePhoto src={urls.get(photo.path)} alt={`Photo ${i + 1} of ${name(profile)}`} />
                <figcaption className="text-xs text-ink2">{words(photo.moderation)}</figcaption>
              </figure>
            ))}
          </div>
        ) : (
          <p className="text-sm text-ink2">
            {profile.photos.length} photo{profile.photos.length === 1 ? "" : "s"}. Your role can&apos;t
            see them.
          </p>
        )}
        <dl className="max-w-prose space-y-2">
          {profile.prompts.map((prompt) => (
            <div key={prompt.question}>
              <dt className="text-xs text-ink2">{prompt.question}</dt>
              <dd className="break-words">{prompt.answer}</dd>
            </div>
          ))}
        </dl>
      </Section>

      <Section id="intros" title="Introductions">
        {member.intros.length === 0 ? (
          nothing
        ) : (
          <ul>
            {member.intros.map((intro) => (
              <li key={intro.intro_id} className="border-b border-hairline py-2 text-sm">
                <Link href={`/admin/members/${intro.with.id}`} className={textLink}>
                  {name(intro.with)}
                </Link>{" "}
                · {words(intro.status)} · {intro.sent_at ? formatDateTime(intro.sent_at) : "not sent"}
              </li>
            ))}
          </ul>
        )}
      </Section>

      <Section id="dates" title="Dates">
        {member.dates.length === 0 ? (
          nothing
        ) : (
          <ul key={round}>
            {member.dates.map((date) => (
              <li key={date.date_id} className="border-b border-hairline py-2 text-sm [&>details]:border-b-0">
                <p>
                  {date.starts_at ? formatDateTime(date.starts_at) : "No time yet"} ·{" "}
                  {date.venue_name ?? "no café yet"} · with{" "}
                  <Link href={`/admin/members/${date.with.id}`} className={textLink}>
                    {name(date.with)}
                  </Link>{" "}
                  · {words(date.status)}
                  {date.cancel_kind ? ` (${words(date.cancel_kind)})` : ""}
                </p>
                {cancelledWords(date) ? (
                  <p className="break-words text-ink2">{cancelledWords(date)}</p>
                ) : null}
                {safety && isToCome(date, new Date(now)) ? (
                  <CancelDateForm dateId={date.date_id} fields={fields} />
                ) : null}
              </li>
            ))}
          </ul>
        )}
      </Section>

      {member.no_shows.length > 0 ? (
        <Section id="no-shows" title="Said not to have turned up">
          <ul key={round}>
            {member.no_shows.map((claim) => (
              <li key={claim.date_id} className="border-b border-hairline py-2 text-sm [&>details]:border-b-0">
                <p>
                  By{" "}
                  <Link href={`/admin/members/${claim.by.id}`} className={textLink}>
                    {name(claim.by)}
                  </Link>
                  , {formatDateTime(claim.at)} · {noShowWords(claim.outcome)}
                </p>
                <p className="text-ink2">
                  {cafeWords(cafe, claim.date_id, profile.id, profile.first_name || "this member")}
                </p>
                {safety && canLift(claim) ? (
                  <ReasonForm
                    id={`no-show-${claim.date_id}`}
                    summary="Take this no-show back"
                    effect="It no longer counts against them: reliability is restored and any pause ends, and they are told. A refund already made stays."
                    confirm="Take it back"
                    fields={{ ...fields, date_id: claim.date_id }}
                    action={liftPenalty}
                  />
                ) : null}
              </li>
            ))}
          </ul>
        </Section>
      ) : null}

      <Section id="incidents" title="Calls for help and missed check-ins">
        {member.incidents.length === 0 ? (
          safety ? (
            nothing
          ) : (
            <p className="text-sm text-ink2">
              None of their own. What others asked about a date is for the safety team.
            </p>
          )
        ) : (
          <ul>
            {member.incidents.map((incident) => (
              <li key={incident.checkin_id} className="border-b border-hairline py-2">
                <IncidentSummary incident={incident} link={safety} />
              </li>
            ))}
          </ul>
        )}
      </Section>

      <Section id="support" title="Messages to support">
        {member.support.length === 0 ? (
          seesAllSupport ? (
            nothing
          ) : (
            <p className="text-sm text-ink2">
              None that your role can see: messages about safety, and ones sent while they were
              suspended or refused.
            </p>
          )
        ) : (
          <ul>
            {member.support.map((item) => (
              <li key={item.request_id} className="border-b border-hairline py-2 text-sm">
                <p className="text-xs text-ink2">
                  {item.reference} · {topicWords(item.topic)} · {formatDateTime(item.created_at)} ·{" "}
                  {item.status === "open" ? "open" : "closed"}
                </p>
                <p className="max-w-prose break-words whitespace-pre-wrap">{item.message}</p>
                <SupportThread replies={item.replies} viewer={viewer.userId} />
                {item.close_note ? (
                  <p className="text-ink2">Closed without a reply: {item.close_note}</p>
                ) : null}
              </li>
            ))}
          </ul>
        )}
      </Section>

      <Section id="payments" title="Payments">
        {payments.length === 0 ? (
          nothing
        ) : (
          <ul key={round}>
            {payments.map((payment) => (
              <li key={payment.payment_id} className="border-b border-hairline py-2 text-sm [&>details]:border-b-0">
                <p>
                  {rupees(payment.amount_paise)} · {words(payment.purpose)} ·{" "}
                  {paymentStateWords(payment)} · {formatDateTime(payment.created_at)}
                </p>
                <RefundList refunds={payment.refunds} />
                {money && payment.refundable_paise > 0 ? (
                  <RefundForm
                    // Comes back folded and filled with what is left after a refund.
                    key={payment.refundable_paise}
                    paymentId={payment.payment_id}
                    paid={payment.amount_paise}
                    refundablePaise={payment.refundable_paise}
                    fields={fields}
                  />
                ) : null}
              </li>
            ))}
          </ul>
        )}
      </Section>

      <Section id="reports" title="Reports">
        <Reports title="About them" reports={member.reports_about} linked={safety} />
        <Reports
          title="Raised by them"
          reports={member.reports_by}
          linked={safety}
          withheld={safety ? undefined : "Only the safety team sees what a member has reported."}
        />
      </Section>

      <Section id="history" title="History">
        {history.length === 0 ? (
          nothing
        ) : (
          <ul>
            {history.map((entry, i) => (
              <li key={`${entry.at}-${entry.action}-${i}`} className="border-b border-hairline py-2 text-sm">
                {[auditWords(entry.action, entry.meta), actorWords(entry, viewer.userId, emails)]
                  .filter(Boolean)
                  .join(" ")}{" "}
                · {formatDateTime(entry.at)}
                {entryDate(entry) ? <span className="block break-words">{entryDate(entry)}</span> : null}
                {auditNote(entry.meta) ? (
                  <span className="block break-words text-ink2">{auditNote(entry.meta)}</span>
                ) : null}
              </li>
            ))}
          </ul>
        )}
        <p className="text-xs text-ink2">Views of this page are recorded too and not listed here.</p>
      </Section>
    </div>
  );
}
