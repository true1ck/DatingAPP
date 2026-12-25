import type { Metadata } from "next";
import Link from "next/link";
import { ActionForm } from "@/components/action-form";
import { Badge } from "@/components/badge";
import { button, input, textLink } from "@/components/button";
import { Empty, ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { PrivatePhoto } from "@/components/private-photo";
import { ReasonBox } from "@/components/reason-box";
import { getSentToSafety, SentToSafetyList } from "@/components/sent-to-safety";
import { labelText } from "@/components/staff-forms";
import { SubmitButton } from "@/components/submit-button";
import { signedPhotoUrls } from "@/lib/admin/photos";
import { reviewStatsWords, type ReviewStats } from "@/lib/admin/trust";
import { decidedAbout, safetyOutcome } from "@/lib/admin/sent-to-safety";
import {
  decidedWords,
  flagCategories,
  flagWords,
  identityChecks,
  intentWords,
  photoWords,
  PROFILE_QUEUE_LIMIT,
  READY_REASONS,
  reviewError,
  type Decided,
  type ReviewProfile,
} from "@/lib/admin/review";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { formatDateTime, waitingFor } from "@/lib/format";
import { reviewerRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";
import { claimProfile, decideProfile, sendToSafety } from "./actions";

export const metadata: Metadata = { title: "Profile review" };

const href = (query: Record<string, string>) => ({ pathname: "/admin/review", query });

export default async function ReviewPage({ searchParams }: PageProps<"/admin/review">) {
  await requireStaff(reviewerRoles);
  const params = await searchParams;
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_review_queue");
  if (error) return <ErrorNotice>{reviewError(rpcCode(error))}</ErrorNotice>;

  const queue = data as unknown as ReviewProfile[];
  const index = Math.max(0, queue.findIndex((p) => p.user_id === params.id));
  const profile = queue[index];
  const next = queue[index + 1] ?? (index > 0 ? queue[0] : undefined);
  // Only the open profile's photos are signed.
  const urls = await signedPhotoUrls(profile?.photos.map((photo) => photo.path) ?? []);
  const message = reviewError(params.error);
  // What was just decided, from the record, so that it names the right person.
  let decided: string | null = null;
  if (typeof params.done === "string" && isUuid(params.done)) {
    const found = await supabase.rpc("admin_review_decided", { user_id: params.done });
    if (!found.error) decided = decidedWords(found.data as unknown as Decided);
  }
  const held = profile?.claim && !profile.claim.mine ? profile.claim : null;
  const sent = await getSentToSafety();
  const stats = await supabase.rpc("admin_review_stats");
  const count = queue.length >= PROFILE_QUEUE_LIMIT ? `${queue.length}+` : String(queue.length);

  return (
    <div className="space-y-6">
      <PageHead
        context={queue.length === 1 ? "1 profile waiting" : `${count} profiles waiting`}
        title="Profile review"
        actions={
          next ? (
            <Link href={href({ id: next.user_id })} className={button.quiet}>
              Next profile
            </Link>
          ) : null
        }
      />
      {stats.error ? null : (
        <p className="text-sm text-ink2">
          {reviewStatsWords(stats.data as unknown as ReviewStats)}
        </p>
      )}
      {message ? <ErrorNotice>{message}</ErrorNotice> : null}
      {decided ? <Notice>{decided}</Notice> : null}
      {params.flagged ? (
        <Notice>Sent to the safety team. Approve after they have finished.</Notice>
      ) : null}

      {!profile ? (
        <Empty>No profiles are waiting.</Empty>
      ) : (
        <div className="flex flex-col gap-8 side:grid side:grid-cols-[13rem_minmax(0,1fr)]">
          <nav aria-label="Waiting profiles" className="order-last side:order-none">
            <h2 className="mb-1 text-xs font-medium text-ink2 side:sr-only">Waiting</h2>
            <ul className="border-t border-ink">
              {queue.map((p) => (
                <li key={p.user_id} className="border-b border-hairline">
                  <Link
                    href={href({ id: p.user_id })}
                    aria-current={p.user_id === profile.user_id ? "true" : undefined}
                    className="flex min-h-11 items-center justify-between gap-2 px-2 py-1.5 text-sm hover:bg-soft aria-[current=true]:bg-soft aria-[current=true]:font-semibold"
                  >
                    <span className="min-w-0 truncate">
                      {p.first_name}, {p.age}
                      {p.claim ? (
                        <span className="block truncate text-xs font-normal text-ink2">
                          {p.claim.mine ? "You're on it" : `With ${p.claim.by ?? "a colleague"}`}
                        </span>
                      ) : null}
                    </span>
                    <span className="shrink-0 text-xs text-ink2">{waitingFor(p.submitted_at)}</span>
                  </Link>
                </li>
              ))}
            </ul>
          </nav>

          <article key={profile.user_id} className="min-w-0 space-y-6">
            <div>
              <h2 className="font-serif text-[30px] leading-tight">
                {profile.first_name}, {profile.age} · {profile.gender} ·{" "}
                {profile.area ?? profile.city_code}
              </h2>
              <p>
                {[profile.job_title, profile.company, profile.education]
                  .filter(Boolean)
                  .join(" · ")}
              </p>
              <p className="text-xs text-ink2">
                Sent {formatDateTime(profile.submitted_at)} · legal name starts{" "}
                {profile.legal_initial ?? "unknown"}
              </p>
            </div>

            {held ? (
              <p className="border-y border-t-ink border-b-hairline py-3 text-sm">
                {held.by ?? "A colleague"} has said they are reviewing this one.
              </p>
            ) : null}
            {profile.claim?.mine ? null : (
              <form action={claimProfile}>
                <input type="hidden" name="user_id" value={profile.user_id} />
                {held ? <input type="hidden" name="take_over" value="yes" /> : null}
                <SubmitButton className={button.quiet}>
                  {held ? "Take it over" : "I'm reviewing this"}
                </SubmitButton>
              </form>
            )}
            {profile.with_safety ? <Badge tone="urgent">With the safety team</Badge> : null}
            {decidedAbout(sent, profile.user_id).map((item) => (
              <p key={item.report_id} className="border-y border-t-ink border-b-hairline py-3 text-sm">
                Sent to safety on {formatDateTime(item.sent_at)}. {safetyOutcome(item)}
                {item.decided_at ? ` on ${formatDateTime(item.decided_at)}` : ""}.
                {item.decided_by ? ` Ask ${item.decided_by} if you are still worried.` : ""}
              </p>
            ))}

            <dl className="grid gap-x-6 border-t border-ink wide:grid-cols-3">
              {[
                ["Looking for", intentWords(profile.intent)],
                ["Height", profile.height_cm ? `${profile.height_cm} cm` : "Not said"],
                ["Languages", profile.languages.join(", ") || "Not said"],
              ].map(([label, value]) => (
                <div key={label} className="border-b border-hairline py-2 text-sm">
                  <dt className="text-xs text-ink2">{label}</dt>
                  <dd>{value}</dd>
                </div>
              ))}
            </dl>

            {profile.flags.length > 0 ? (
              <ul aria-label="Flags" className="flex flex-wrap gap-2">
                {[...new Set(profile.flags)].map((flag) => (
                  <li key={flag} className="rounded-chip border border-accent px-2.5 py-1 text-xs text-accent-text">
                    {flagWords(flag)}
                  </li>
                ))}
              </ul>
            ) : null}

            <ul className="grid grid-cols-2 gap-3 wide:grid-cols-3">
              {profile.verification?.selfie ? (
                <li className="rounded-thumb ring-2 ring-ink ring-offset-2 ring-offset-paper">
                  {/* Read through this site, so that no address to it exists. */}
                  <PrivatePhoto
                    src={`/admin/review/${profile.user_id}/selfie`}
                    alt={`Selfie ${profile.first_name} took for the identity check`}
                  />
                  <p className="mt-1 text-xs font-medium">Selfie from the identity check</p>
                </li>
              ) : null}
              {profile.photos.map((photo) => (
                <li key={photo.id}>
                  <PrivatePhoto
                    src={urls.get(photo.path)}
                    alt={`Photo ${photo.position + 1} of ${profile.first_name}`}
                  />
                  <p className="mt-1 text-xs text-ink2">{photoWords(photo)}</p>
                </li>
              ))}
            </ul>
            {profile.verification?.selfie ? null : (
              <p className="text-sm text-ink2">
                There is no selfie to compare with: it is deleted 30 days after the check.
              </p>
            )}

            <dl className="grid gap-x-6 border-t border-ink wide:grid-cols-2">
              {identityChecks(profile.verification).map((check) => (
                <div key={check.label} className="flex justify-between gap-3 border-b border-hairline py-2 text-sm">
                  <dt className="text-ink2">{check.label}</dt>
                  <dd className={check.concern ? "font-medium text-accent-text" : ""}>{check.result}</dd>
                </div>
              ))}
            </dl>

            <dl className="space-y-4">
              {profile.prompts.map((prompt) => (
                <div key={prompt.id}>
                  <dt className="text-xs text-ink2">
                    {prompt.question}
                    {prompt.moderation === "approved" ? "" : " · not yet approved"}
                  </dt>
                  <dd className="font-serif text-[22px] leading-snug break-words">{prompt.answer}</dd>
                </div>
              ))}
            </dl>

            {profile.interview.length > 0 ? (
              <section aria-label="Interview answers" className="space-y-3 border-t border-ink pt-4">
                <h3 className="font-serif text-[24px] leading-tight">From the interview</h3>
                <dl className="max-w-prose space-y-3">
                  {profile.interview.map((answer) => (
                    <div key={answer.question}>
                      <dt className="text-xs text-ink2">{answer.question}</dt>
                      <dd className="break-words whitespace-pre-wrap">{answer.answer}</dd>
                    </div>
                  ))}
                </dl>
              </section>
            ) : null}

            <div className="border-t border-ink pt-4">
            <ActionForm action={decideProfile} className="space-y-3">
              <input type="hidden" name="user_id" value={profile.user_id} />
              {/* What was read: an approval of anything newer is refused. */}
              <input type="hidden" name="seen_edits" value={profile.edits ?? ""} />
              <ReasonBox
                name="reason"
                label="What needs to change (the member sees this)"
                maxLength={500}
                ready={READY_REASONS}
              />
              <div className="flex flex-wrap gap-2">
                <SubmitButton name="decision" value="approve" className={button.primary}>
                  Approve
                </SubmitButton>
                <SubmitButton name="decision" value="request_changes" className={button.quiet}>
                  Request changes
                </SubmitButton>
                <SubmitButton name="decision" value="reject" className={button.danger}>
                  Reject
                </SubmitButton>
              </div>
              <label className="flex min-h-11 items-center gap-2 text-sm side:min-h-9">
                <input type="checkbox" name="final" value="yes" className="size-5 shrink-0" />
                Rejecting is final: I mean to reject {profile.first_name} for good
              </label>
              <p className="max-w-prose text-xs text-ink2">
                Request changes: they read your words, can change their profile and send it in
                again. Reject: final. They are told we can&apos;t accept it and can write to us.{" "}
                <Link href="/admin/edits" className={textLink}>
                  Edits from approved members are checked separately.
                </Link>
              </p>
            </ActionForm>
            </div>

            {profile.with_safety ? null : (
              <div className="max-w-xl">
                <ActionForm action={sendToSafety} summary="Send to the safety team" className="space-y-3">
                  <input type="hidden" name="user_id" value={profile.user_id} />
                  <p className="text-sm">
                    For what a change to the profile can&apos;t put right. They decide about the
                    person, and you can&apos;t approve until they have.
                  </p>
                  <div>
                    <label htmlFor="flag-category" className={labelText}>
                      What worries you
                    </label>
                    <select id="flag-category" name="category" required defaultValue="" className={input}>
                      <option value="" disabled>
                        Choose one
                      </option>
                      {flagCategories.map((category) => (
                        <option key={category.value} value={category.value}>
                          {category.label}
                        </option>
                      ))}
                    </select>
                  </div>
                  <div>
                    <label htmlFor="flag-note" className={labelText}>
                      What you saw
                    </label>
                    <textarea
                      id="flag-note"
                      name="note"
                      required
                      minLength={5}
                      maxLength={500}
                      className={`${input} min-h-20 side:min-h-20`}
                    />
                  </div>
                  <SubmitButton className={button.quiet}>Send to safety</SubmitButton>
                </ActionForm>
              </div>
            )}
          </article>
        </div>
      )}
      <SentToSafetyList items={sent} />
    </div>
  );
}
