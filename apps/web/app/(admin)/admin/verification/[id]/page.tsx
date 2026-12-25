import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import type { ReactNode } from "react";
import { ActionForm } from "@/components/action-form";
import { Badge } from "@/components/badge";
import { BannedFaces } from "@/components/banned-faces";
import { button, input, textLink } from "@/components/button";
import { ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { labelText } from "@/components/staff-forms";
import { SubmitButton } from "@/components/submit-button";
import { FailForm, PassForm } from "@/components/verification-forms";
import { telUrl } from "@/lib/admin/safety";
import {
  callHours,
  indianDate,
  isLate,
  verificationError,
  verificationNotice,
} from "@/lib/admin/verification";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { formatDateTime, waitingFor } from "@/lib/format";
import { safetyRoles } from "@/lib/roles";
import { getVerificationQueue } from "@/lib/rpc/verification";
import { createClient } from "@/lib/supabase/server";
import { claimCheck, missedCall } from "../actions";

export const metadata: Metadata = { title: "Identity check" };

const heading = "border-b border-ink pb-1 font-serif text-[28px] leading-tight";

function Back() {
  return (
    <Link href="/admin/verification" className={`${textLink} text-sm`}>
      Identity checks
    </Link>
  );
}

function Part({ title, children }: { title: string; children: ReactNode }) {
  return (
    <div>
      <h3 className="mb-1 text-sm font-semibold">{title}</h3>
      {children}
    </div>
  );
}

function Missed({ id, missed }: { id: string; missed: number }) {
  return (
    <ActionForm
      // Comes back folded once the call is noted.
      key={missed}
      action={missedCall}
      summary="Nobody answered"
    >
      <input type="hidden" name="verification_id" value={id} />
      <p className="text-sm">
        The call is noted with the time, so whoever tries next can see it. It isn&apos;t one of their
        tries. They get a message that we tried to ring them.
      </p>
      <div>
        <label htmlFor="missed-note" className={labelText}>
          Note for your colleagues (optional)
        </label>
        <input id="missed-note" name="note" maxLength={500} autoComplete="off" className={input} />
      </div>
      <SubmitButton className={button.primary}>Record the missed call</SubmitButton>
    </ActionForm>
  );
}

function CallSteps({ minAge }: { minAge: number }) {
  return (
    <section aria-labelledby="call" className="space-y-4 text-sm">
      <h2 id="call" className={heading}>
        Doing the call
      </h2>
      <ol className="list-decimal space-y-1.5 pl-5">
        <li>
          Ring the number with video on, from somewhere nobody else can see your screen. Say you are
          calling from Mila to check their identity, and ask whether now is a good moment.
        </li>
        <li>Check that the person on screen is the person in the selfie.</li>
        <li>
          Ask them to hold their ID beside their face: Aadhaar, PAN card, passport, driving licence
          or voter ID. An Aadhaar with the first eight digits covered is fine.
        </li>
        <li>
          Check the photo on the ID, then read the date of birth and the last four characters of the
          number.
        </li>
        <li>
          Record the result below while you are still talking, and ask them to open Mila afterwards
          to see it.
        </li>
      </ol>
      <Part title="Never">
        <p className="border-y border-t-danger border-b-hairline py-2">
          Never photograph, screenshot or record the call or the ID, and never ask them to send it.
          Never write down an Aadhaar or any other whole ID number, here or anywhere else. Mila keeps
          the date of birth, the kind of ID, its last four characters and the gender shown on it.
        </p>
      </Part>
      <Part title="No answer">
        <p>
          Record the missed call below and try again later; the check stays in the list. Never fail
          someone for not answering: a fail uses one of their tries and tells them they didn&apos;t
          pass.
        </p>
      </Part>
      <Part title={`Under ${minAge}`}>
        <p>
          Enter the date of birth from the ID. Tell them Mila is only for people {minAge} and over.
          Saving it closes their account.
        </p>
      </Part>
    </section>
  );
}

export default async function CheckPage({
  params,
  searchParams,
}: PageProps<"/admin/verification/[id]">) {
  await requireStaff(safetyRoles);
  const { id } = await params;
  const { done, error: code } = await searchParams;
  const notice = verificationNotice(done);
  const problem = verificationError(code);
  if (!isUuid(id)) notFound();
  const supabase = await createClient();
  const [{ checks, error }, config] = await Promise.all([
    getVerificationQueue(),
    supabase.rpc("get_public_config"),
  ]);
  if (error) return <ErrorNotice>{verificationError(rpcCode(error))}</ErrorNotice>;
  if (config.error) throw new Error(`get_public_config failed: ${config.error.code}`);
  const check = checks.find((c) => c.verification_id === id);
  if (!check) {
    return (
      <div className="space-y-4">
        <Back />
        <PageHead title="Nothing to check" />
        <Notice>{verificationError("not_pending")}</Notice>
      </div>
    );
  }
  const minAge = (config.data as { min_join_age: number }).min_join_age;
  const forms = { verificationId: check.verification_id, today: indianDate(), minAge };
  const who = check.phone_e164 ?? "No number";
  const held = check.claim && !check.claim.mine ? check.claim : null;

  return (
    <div className="space-y-6">
      <div className="space-y-3">
        <Back />
        <PageHead
          context={`${check.first_name ? `${check.first_name} · ` : ""}waiting ${waitingFor(
            check.waiting_since,
          )} · try ${check.attempts} of 3 today`}
          title={who}
          actions={
            check.phone_e164 ? (
              <a href={telUrl(check.phone_e164)} className={button.primary}>
                Call {check.phone_e164}
              </a>
            ) : null
          }
        />
        {isLate(check.waiting_since) ? <Badge tone="urgent">Waiting over two days</Badge> : null}
      </div>
      {notice ? <Notice>{notice}</Notice> : null}
      {problem ? <ErrorNotice>{problem}</ErrorNotice> : null}
      {held ? (
        <p className="border-y border-t-danger border-b-hairline py-3 text-sm font-medium text-danger">
          {held.by ?? "A colleague"} is calling this person. Don&apos;t ring unless they can&apos;t.
        </p>
      ) : null}
      {check.claim?.mine ? (
        <p className="text-sm font-medium">You&apos;re calling this person.</p>
      ) : (
        <form action={claimCheck}>
          <input type="hidden" name="verification_id" value={check.verification_id} />
          {held ? <input type="hidden" name="take_over" value="yes" /> : null}
          <SubmitButton className={button.quiet}>
            {held ? "Take it over" : "I'm calling them now"}
          </SubmitButton>
        </form>
      )}
      <p className="text-sm">
        Calls are made between {callHours(check.call_window)}, India time.
        {check.missed_calls > 0 && check.last_call_at
          ? ` Not answered ${check.missed_calls} ${check.missed_calls === 1 ? "time" : "times"}, last ${formatDateTime(check.last_call_at)}.`
          : ""}
        {check.call_note
          ? ` Note from ${check.call_note_by ?? "a colleague"}: ${check.call_note}`
          : ""}
      </p>
      <div className="max-w-xl">
        <Missed id={check.verification_id} missed={check.missed_calls} />
      </div>
      {check.provider === "cashfree" ? (
        <Notice>
          The automatic check couldn&apos;t decide whether the selfie shows a live person. Look
          closely on the call.
        </Notice>
      ) : null}

      <div className="grid gap-6 wide:grid-cols-[minmax(0,17rem)_minmax(0,1fr)]">
        <figure>
          {check.selfie_path ? (
            // Not next/image: its server-side cache would keep the picture.
            // eslint-disable-next-line @next/next/no-img-element
            <img
              src={`/admin/verification/${check.verification_id}/selfie`}
              alt="Selfie taken in the app"
              referrerPolicy="no-referrer"
              className="w-full max-w-72 rounded-thumb bg-soft"
            />
          ) : (
            <p className="border-y border-t-danger border-b-hairline py-3 text-sm text-danger">
              The selfie has been deleted: it is kept for 30 days. You can&apos;t compare the face, so
              fail this check and ask them to start again.
            </p>
          )}
          <figcaption className="mt-1 text-xs text-ink2">
            Selfie taken {formatDateTime(check.waiting_since)}. Don&apos;t save or copy it.
          </figcaption>
        </figure>
        <CallSteps minAge={minAge} />
      </div>

      <BannedFaces selfieId={check.verification_id} />

      <section aria-labelledby="result" className="space-y-4">
        <h2 id="result" className={heading}>
          Record the result
        </h2>
        {check.selfie_path ? <PassForm key={check.verification_id} {...forms} /> : null}
        <FailForm key={`fail-${check.verification_id}`} {...forms} />
      </section>
    </div>
  );
}
