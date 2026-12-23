import type { Metadata } from "next";
import Link from "next/link";
import { button, textLink } from "@/components/button";
import { NoteField } from "@/components/note-field";
import { Empty, ErrorNotice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { PrivatePhoto } from "@/components/private-photo";
import { SubmitButton } from "@/components/submit-button";
import { signedPhotoUrls } from "@/lib/admin/photos";
import {
  flagWords,
  identityChecks,
  photoWords,
  PROFILE_QUEUE_LIMIT,
  READY_REASONS,
  readyReason,
  reviewError,
  type ReviewProfile,
} from "@/lib/admin/review";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { formatDateTime, waitingFor } from "@/lib/format";
import { reviewerRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";
import { decideProfile } from "./actions";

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
      {message ? <ErrorNotice>{message}</ErrorNotice> : null}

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

            <form action={decideProfile} className="space-y-3 border-t border-ink pt-4">
              <input type="hidden" name="user_id" value={profile.user_id} />
              <div className="flex flex-wrap items-center gap-2">
                <span className="text-xs text-ink2">Ready-made reasons</span>
                {READY_REASONS.map((reason) => (
                  <Link
                    key={reason.key}
                    href={href({ id: profile.user_id, reason: reason.key })}
                    scroll={false}
                    replace
                    aria-current={params.reason === reason.key ? "true" : undefined}
                    className={`${button.quiet} aria-[current=true]:border-ink`}
                  >
                    {reason.label}
                  </Link>
                ))}
              </div>
              <NoteField
                // A picked reason replaces what the box shows.
                key={`${profile.user_id}:${String(params.reason ?? "")}`}
                name="reason"
                label="What needs to change (the member sees this)"
                maxLength={500}
                defaultValue={readyReason(params.reason)}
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
              <p className="text-xs text-ink2">
                Requesting changes and rejecting both ask the member to change their profile and
                show them your words.{" "}
                <Link href="/admin/edits" className={textLink}>
                  Edits from approved members are checked separately.
                </Link>
              </p>
            </form>
          </article>
        </div>
      )}
    </div>
  );
}
