import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { ActionForm } from "@/components/action-form";
import { button, textLink } from "@/components/button";
import { ErrorNotice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { PrivatePhoto } from "@/components/private-photo";
import { SubmitButton } from "@/components/submit-button";
import { formatParts, matchError } from "@/lib/admin/matches";
import {
  basics,
  interviewRows,
  mustsOf,
  nicesOf,
  type FullProfile,
  type PairProfiles,
} from "@/lib/admin/pair";
import { signedPhotoUrls } from "@/lib/admin/photos";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { reviewerRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";
import { pairAction } from "../../actions";

export const metadata: Metadata = { title: "Compare profiles" };

const heading = "border-b border-ink pb-1 font-serif text-[28px] leading-tight";

/** Two columns that stay side by side from 700px, one under the other below it. */
function Pair({ children }: { children: React.ReactNode }) {
  return <div className="grid gap-6 wide:grid-cols-2">{children}</div>;
}

function Photos({ member, urls }: { member: FullProfile; urls: Map<string, string> }) {
  return (
    <div className="space-y-2">
      <h2 className="font-serif text-[28px] leading-tight break-words">{member.first_name}</h2>
      {member.photos.length === 0 ? <p className="text-sm text-ink2">No approved photos.</p> : null}
      <div className="grid grid-cols-3 gap-2">
        {member.photos.map((path, i) => (
          <PrivatePhoto key={path} src={urls.get(path)} alt={`Photo ${i + 1} of ${member.first_name}`} />
        ))}
      </div>
    </div>
  );
}

function Words({ title, items, none }: { title: string; items: string[]; none: string }) {
  return (
    <div className="space-y-1">
      <h3 className="text-xs font-medium text-ink2">{title}</h3>
      {items.length === 0 ? <p className="text-sm text-ink2">{none}</p> : null}
      <ul className="text-sm">
        {items.map((item) => (
          <li key={item}>{item}</li>
        ))}
      </ul>
    </div>
  );
}

function Table({
  caption,
  names,
  rows,
}: {
  caption: string;
  names: [string, string];
  rows: { label: string; a: string; b: string }[];
}) {
  return (
    <table className="table text-sm">
      <thead>
        <tr>
          <th scope="col">{caption}</th>
          <th scope="col">{names[0]}</th>
          <th scope="col">{names[1]}</th>
        </tr>
      </thead>
      <tbody>
        {rows.map((row) => (
          <tr key={row.label}>
            <th scope="row" className="py-3 pr-3 text-left text-xs font-medium text-ink2 max-wide:block">
              {row.label}
            </th>
            <td data-label={names[0]} className="break-words">
              {row.a}
            </td>
            <td data-label={names[1]} className="break-words">
              {row.b}
            </td>
          </tr>
        ))}
      </tbody>
    </table>
  );
}

export default async function ComparePage({ params }: PageProps<"/admin/matches/pair/[id]">) {
  await requireStaff(reviewerRoles);
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_pair_profiles", { intro_id: id });
  if (error) return <ErrorNotice>{matchError(rpcCode(error))}</ErrorNotice>;
  const pair = data as unknown as PairProfiles;
  const { a, b } = pair;
  const urls = await signedPhotoUrls([...a.photos, ...b.photos]);
  const names: [string, string] = [a.first_name, b.first_name];
  const back = {
    pathname: "/admin/matches",
    query: { city: pair.city_code, ...(pair.run_id ? { run: pair.run_id } : {}) },
  };
  const unsent = ["proposed", "approved", "held"].includes(pair.status);

  return (
    <div className="space-y-8">
      <div className="space-y-3">
        <Link href={back} className={`${textLink} text-sm`}>
          Match review
        </Link>
        <PageHead
          context={[
            `match score ${pair.final ?? "not scored"}`,
            pair.status,
            pair.travel_minutes === null ? null : `about ${pair.travel_minutes} minutes apart`,
          ]
            .filter(Boolean)
            .join(" · ")}
          title={`${a.first_name} and ${b.first_name}`}
        />
      </div>

      <Pair>
        <Photos member={a} urls={urls} />
        <Photos member={b} urls={urls} />
      </Pair>

      <Pair>
        {[
          { member: a, other: b, score: pair.score_ab, parts: pair.parts?.ab, note: pair.note_for_a },
          { member: b, other: a, score: pair.score_ba, parts: pair.parts?.ba, note: pair.note_for_b },
        ].map(({ member, other, score, parts, note }) => (
          <div key={member.id} className="space-y-1 border-y border-hairline py-3 text-sm">
            <p>
              Fit of {other.first_name} for {member.first_name}: {score ?? "not scored"}
            </p>
            {parts ? <p className="text-xs break-words text-ink2">{formatParts(parts)}</p> : null}
            <p className="break-words">
              <span className="text-ink2">Note {member.first_name} will see: </span>
              {note ?? "none yet"}
            </p>
          </div>
        ))}
      </Pair>

      <section aria-labelledby="basics" className="space-y-3">
        <h2 id="basics" className={heading}>
          Profiles
        </h2>
        <Table caption="About" names={names} rows={basics(a, b)} />
      </section>

      <section aria-labelledby="prompts" className="space-y-3">
        <h2 id="prompts" className={heading}>
          Prompts
        </h2>
        <Pair>
          {[a, b].map((member) => (
            <div key={member.id} className="space-y-2">
              <h3 className="text-xs font-medium text-ink2">{member.first_name}</h3>
              {member.prompts.length === 0 ? <p className="text-sm text-ink2">None.</p> : null}
              <dl className="space-y-2">
                {member.prompts.map((prompt) => (
                  <div key={prompt.question}>
                    <dt className="text-xs text-ink2">{prompt.question}</dt>
                    <dd className="break-words">{prompt.answer}</dd>
                  </div>
                ))}
              </dl>
            </div>
          ))}
        </Pair>
      </section>

      <section aria-labelledby="asks" className="space-y-3">
        <h2 id="asks" className={heading}>
          What they ask for
        </h2>
        <Pair>
          {[a, b].map((member) => (
            <div key={member.id} className="space-y-3">
              <Words title={`${member.first_name}: must have`} items={mustsOf(member)} none="No musts." />
              <Words title={`${member.first_name}: nice to have`} items={nicesOf(member)} none="Nothing listed." />
            </div>
          ))}
        </Pair>
      </section>

      <section aria-labelledby="interview" className="space-y-3">
        <h2 id="interview" className={heading}>
          Interview
        </h2>
        <Table caption="Question" names={names} rows={interviewRows(a, b)} />
      </section>

      {unsent ? (
        <ActionForm key={pair.status} action={pairAction} className="flex flex-wrap gap-2">
          <input type="hidden" name="city" value={pair.city_code} />
          <input type="hidden" name="run" value={pair.run_id ?? ""} />
          <input type="hidden" name="intro_id" value={pair.intro_id} />
          <SubmitButton name="action" value="approve" className={button.primary}>
            Approve
          </SubmitButton>
          <SubmitButton name="action" value="hold" className={button.quiet}>
            Hold
          </SubmitButton>
          <Link href={back} className={button.quiet}>
            Back to edit notes or swap
          </Link>
        </ActionForm>
      ) : null}
    </div>
  );
}
