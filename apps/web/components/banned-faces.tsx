// The banned accounts to hold a new selfie against: what the photo provider
// matched, and pictures to compare by eye.

import Link from "next/link";
import { Badge } from "@/components/badge";
import { textLink } from "@/components/button";
import { ErrorNotice } from "@/components/notice";
import { faceWords, type BannedFace, type FaceCheck } from "@/lib/admin/trust";
import { formatDate } from "@/lib/format";
import { createClient } from "@/lib/supabase/server";

function Faces({ label, faces }: { label: string; faces: BannedFace[] }) {
  return (
    <ul aria-label={label} className="grid grid-cols-2 gap-3 wide:grid-cols-4">
      {faces.map((face) => (
        <li key={face.id} className="text-sm">
          {face.has_picture ? (
            // Not next/image: its server-side cache would keep the picture.
            // eslint-disable-next-line @next/next/no-img-element
            <img
              src={`/admin/faces/${face.id}`}
              alt={`Banned: ${faceWords(face)}`}
              referrerPolicy="no-referrer"
              className="aspect-4/5 w-full rounded-thumb bg-soft object-cover"
            />
          ) : (
            <p className="border-y border-t-ink border-b-hairline py-3">Picture not copied yet.</p>
          )}
          {face.similarity !== null ? (
            <Badge tone="urgent">{Math.round(face.similarity)}% alike</Badge>
          ) : null}
          <p className="mt-1">
            {face.member_id ? (
              <Link href={`/admin/members/${face.member_id}`} className={textLink}>
                {faceWords(face)}
              </Link>
            ) : (
              `${faceWords(face)} · account erased`
            )}
          </p>
          <p className="text-xs text-ink2">Banned {formatDate(face.banned_at)}</p>
        </li>
      ))}
    </ul>
  );
}

/** For one selfie: a verification's id or a selfie check's. */
export async function BannedFaces({ selfieId }: { selfieId: string }) {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_face_check", { selfie_id: selfieId });
  if (error) {
    return <ErrorNotice>The banned accounts couldn&apos;t be read. Reload the page.</ErrorNotice>;
  }
  const check = data as unknown as FaceCheck;
  return (
    <section aria-labelledby="banned" className="space-y-3">
      <h2 id="banned" className="border-b border-ink pb-1 font-serif text-[28px] leading-tight">
        Banned accounts
      </h2>
      {check.matches.length > 0 ? (
        <>
          <p className="border-y border-t-danger border-b-hairline py-3 text-sm font-medium text-danger">
            This selfie looks like someone who was banned. Don&apos;t accept it unless you are sure
            they are different people; if it is them, ban this account.
          </p>
          <Faces label="Matched by the photo check" faces={check.matches} />
        </>
      ) : null}
      {check.look_alikes.length > 0 ? (
        <>
          <p className="text-sm">
            Look at these too: {check.look_alikes.length} of {check.kept} banned faces, likeliest
            first. If one is this person, don&apos;t accept the selfie.
          </p>
          <Faces label="To compare by eye" faces={check.look_alikes} />
        </>
      ) : check.matches.length === 0 ? (
        <p className="text-sm text-ink2">No banned face is kept yet.</p>
      ) : null}
    </section>
  );
}
