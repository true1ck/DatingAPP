// What holds a member's introductions back, on their page: late and repeated
// cancellations, a selfie asked for, a face kept after a ban.

import Link from "next/link";
import { askNewSelfie } from "@/app/(admin)/admin/members/actions";
import { textLink } from "@/components/button";
import { ErrorNotice } from "@/components/notice";
import { ReasonForm } from "@/components/staff-forms";
import { selfieReasonWords, type MemberStanding } from "@/lib/admin/trust";
import { formatDate, formatDateTime } from "@/lib/format";
import { createClient } from "@/lib/supabase/server";

/** For owner and safety staff. `askable` is an approved, open account. */
export async function MemberStandingSection({
  userId,
  askable,
}: {
  userId: string;
  askable: boolean;
}) {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_member_standing", { user_id: userId });
  if (error) return <ErrorNotice>Their standing couldn&apos;t be read. Reload the page.</ErrorNotice>;
  const standing = data as unknown as MemberStanding;
  const check = standing.selfie_check;
  return (
    <section aria-labelledby="standing" className="space-y-3">
      <h2 id="standing" className="border-b border-ink pb-1 font-serif text-[28px] leading-tight">
        Selfies and cancellations
      </h2>
      {check ? (
        <p className="text-sm">
          New selfie asked {formatDate(check.asked_at)}: {selfieReasonWords(check.reason)}.{" "}
          {check.selfie_at ? (
            <Link href={`/admin/verification/again/${check.id}`} className={textLink}>
              Sent {formatDateTime(check.selfie_at)}: check it
            </Link>
          ) : check.reason === "staff" ? (
            "Not sent yet."
          ) : (
            `Not sent yet; wanted by ${formatDate(check.due_by)}.`
          )}
          {check.held ? " No new introductions meanwhile." : ""}
          {check.note ? <span className="block text-ink2">{check.note}</span> : null}
        </p>
      ) : (
        <p className="text-sm text-ink2">
          {standing.last_checked_at
            ? `Selfie last checked ${formatDate(standing.last_checked_at)}.`
            : "No later selfie has been asked for."}
        </p>
      )}
      {standing.face_kept ? (
        <p className="text-sm">A picture of their face is kept to compare with new selfies.</p>
      ) : null}
      {standing.cancellations.length > 0 ? (
        <ul>
          {standing.cancellations.map((cancellation) => (
            <li key={cancellation.at} className="border-b border-hairline py-2 text-sm">
              Cancelled a date {formatDateTime(cancellation.at)}
              {cancellation.late ? ", less than 6 hours ahead" : ""}
              {cancellation.paused_until
                ? `; introductions paused until ${formatDate(cancellation.paused_until)}`
                : ""}
            </li>
          ))}
        </ul>
      ) : (
        <p className="text-sm text-ink2">No cancellations of an agreed time in 90 days.</p>
      )}
      {askable && check?.reason !== "staff" ? (
        <div className="max-w-xl">
          <ReasonForm
            id="selfie-note"
            summary="Verify again"
            effect="They are asked for a new selfie, and get no new introductions until you have accepted it. Chats and booked dates go on. They don't see what you write."
            confirm="Ask for a new selfie"
            fields={{ user_id: userId }}
            action={askNewSelfie}
          />
        </div>
      ) : null}
    </section>
  );
}
