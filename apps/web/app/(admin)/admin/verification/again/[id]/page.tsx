import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { ActionForm } from "@/components/action-form";
import { Badge } from "@/components/badge";
import { BannedFaces } from "@/components/banned-faces";
import { button, textLink } from "@/components/button";
import { ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { PrivatePhoto } from "@/components/private-photo";
import { ReasonForm } from "@/components/staff-forms";
import { SubmitButton } from "@/components/submit-button";
import { signedPhotoUrls } from "@/lib/admin/photos";
import { telUrl } from "@/lib/admin/safety";
import { selfieError, selfieReasonWords, type SelfieCheck } from "@/lib/admin/trust";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { formatDateTime } from "@/lib/format";
import { safetyRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";
import { acceptSelfie, refuseSelfie } from "../actions";

export const metadata: Metadata = { title: "New selfie" };

function Back() {
  return (
    <Link href="/admin/verification" className={`${textLink} text-sm`}>
      Identity checks
    </Link>
  );
}

export default async function SelfieCheckPage({
  params,
}: PageProps<"/admin/verification/again/[id]">) {
  await requireStaff(safetyRoles);
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_selfie_check", { check_id: id });
  if (error) {
    return (
      <div className="space-y-4">
        <Back />
        <PageHead title="Nothing to check" />
        <ErrorNotice>{selfieError(rpcCode(error))}</ErrorNotice>
      </div>
    );
  }
  const check = data as unknown as SelfieCheck;
  const urls = await signedPhotoUrls(check.photos.map((photo) => photo.path));
  const name = check.first_name ?? "This member";

  return (
    <div className="space-y-6">
      <div className="space-y-3">
        <Back />
        <PageHead
          context={`${selfieReasonWords(check.reason)} · sent ${formatDateTime(check.selfie_at)}`}
          title={`Is this still ${name}?`}
        />
        <p className="text-sm">
          <Link href={`/admin/members/${check.user_id}`} className={textLink}>
            Their member page
          </Link>
          {check.phone_e164 ? (
            <>
              {" · "}
              <a href={telUrl(check.phone_e164)} className={textLink}>
                Call {check.phone_e164}
              </a>{" "}
              with video if you are not sure.
            </>
          ) : null}
        </p>
        {check.refusals > 0 ? <Badge tone="warn">Refused {check.refusals} before</Badge> : null}
      </div>
      {check.note ? (
        <Notice>
          Asked by {check.asked_by ?? "a colleague"}: {check.note}
        </Notice>
      ) : null}

      <ul className="grid grid-cols-2 gap-3 wide:grid-cols-4">
        <li className="rounded-thumb ring-2 ring-ink ring-offset-2 ring-offset-paper">
          {/* Read through this site, so that no address to it exists. */}
          <PrivatePhoto src={`/admin/verification/again/${check.check_id}/selfie`} alt="The new selfie" />
          <p className="mt-1 text-xs font-medium">New selfie. Don&apos;t save or copy it.</p>
        </li>
        {check.photos.map((photo) => (
          <li key={photo.id}>
            <PrivatePhoto src={urls.get(photo.path)} alt={`Photo ${photo.position + 1} of ${name}`} />
            <p className="mt-1 text-xs text-ink2">
              {photo.new ? "Not compared before" : "Compared before"}
            </p>
          </li>
        ))}
      </ul>

      <BannedFaces selfieId={check.check_id} />

      <div className="max-w-xl space-y-2 border-t border-ink pt-4">
        <p className="text-sm">
          Accept it when the selfie and every photo with a face in it show the same person.
        </p>
        <ActionForm action={acceptSelfie}>
          <input type="hidden" name="check_id" value={check.check_id} />
          <SubmitButton className={button.primary}>Same person: accept</SubmitButton>
        </ActionForm>
        <ReasonForm
          id="refuse-note"
          summary="Ask for another"
          effect="They read what you write and are asked to send a new selfie. To stop a fake or someone else's account, suspend or ban it from their member page."
          label="What is wrong (the member reads this)"
          maxLength={200}
          confirm="Ask for another"
          fields={{ check_id: check.check_id }}
          action={refuseSelfie}
        />
      </div>
    </div>
  );
}
