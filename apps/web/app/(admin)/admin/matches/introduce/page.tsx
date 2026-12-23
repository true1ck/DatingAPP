import type { Metadata } from "next";
import Link from "next/link";
import { ActionForm } from "@/components/action-form";
import { button, textLink } from "@/components/button";
import { ProfileCard } from "@/components/mini-profile";
import { NoteField } from "@/components/note-field";
import { Empty, ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { SubmitButton } from "@/components/submit-button";
import {
  isTestRun,
  matchError,
  matchNotice,
  partnersFor,
  peopleIn,
  type MatchRun,
  type MiniProfile,
  type Partner,
  type RunSummary,
  type SwapCandidate,
} from "@/lib/admin/matches";
import { signedPhotoUrls } from "@/lib/admin/photos";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { formatDate } from "@/lib/format";
import { reviewerRoles } from "@/lib/roles";
import { getPublicConfig } from "@/lib/rpc/public";
import { createClient } from "@/lib/supabase/server";
import { createIntro } from "./actions";

export const metadata: Metadata = { title: "Introduce by hand" };

/** The longest note the database takes (`intro_note_max_chars`). */
const NOTE_MAX = 220;

const one = (value: string | string[] | undefined) =>
  typeof value === "string" ? value : undefined;

const about = (member: MiniProfile) =>
  [member.age, member.gender, member.area ?? "no area", member.job_title]
    .filter(Boolean)
    .join(" · ");

const heading = "mb-2 font-serif text-[28px] leading-tight";

function PersonRow({
  href,
  member,
  extra,
}: {
  href: { pathname: string; query: Record<string, string> };
  member: MiniProfile;
  extra?: string;
}) {
  return (
    <li className="border-b border-hairline">
      <Link href={href} className="flex min-h-11 flex-wrap items-baseline gap-x-3 py-2 hover:bg-soft">
        <span className="font-medium">{member.first_name}</span>
        <span className="text-sm text-ink2">{about(member)}</span>
        {extra ? <span className="ml-auto text-sm text-ink2">{extra}</span> : null}
      </Link>
    </li>
  );
}

const scoreWords = (partner: Partner) =>
  [
    partner.score === null ? "not scored together" : `score ${partner.score}`,
    partner.at_cap ? "already at this week's limit" : null,
  ]
    .filter(Boolean)
    .join(" · ");

export default async function IntroducePage({
  searchParams,
}: PageProps<"/admin/matches/introduce">) {
  await requireStaff(reviewerRoles);
  const params = await searchParams;
  const supabase = await createClient();

  const cities = await supabase.from("cities").select("code, name").order("code");
  if (cities.error) throw new Error(`could not list cities: ${cities.error.code}`);
  const city = cities.data.find((c) => c.code === one(params.city)) ??
    cities.data.find((c) => c.code === "blr") ??
    cities.data[0] ?? { code: "blr", name: "Bengaluru" };

  const listed = await supabase.rpc("admin_runs", { city_code: city.code });
  if (listed.error) throw new Error(`could not list runs: ${listed.error.code}`);
  // Only runs that paired someone have people to show.
  const runs = (listed.data as unknown as RunSummary[]).filter((r) => (r.pairs_proposed ?? 0) > 0);
  const runId = runs.find((r) => r.id === one(params.run))?.id ?? runs[0]?.id;

  let run: MatchRun | null = null;
  if (runId) {
    const loaded = await supabase.rpc("admin_match_run", { run_id: runId });
    if (loaded.error) return <ErrorNotice>{matchError(rpcCode(loaded.error))}</ErrorNotice>;
    run = loaded.data as unknown as MatchRun;
  }
  const people = peopleIn(run?.pairs ?? []);
  const first = people.find((p) => p.member.id === one(params.a));

  let partners: Partner[] = [];
  if (first) {
    const scored = await supabase.rpc("admin_swap_candidates", {
      intro_id: first.intro_id,
      keep_id: first.member.id,
    });
    if (scored.error) return <ErrorNotice>{matchError(rpcCode(scored.error))}</ErrorNotice>;
    partners = partnersFor(first, scored.data as unknown as SwapCandidate[], people);
  }
  const second = partners.find((p) => p.member.id === one(params.b));

  const to = (query: Record<string, string>) => ({
    pathname: "/admin/matches/introduce",
    query: { city: city.code, ...(runId ? { run: runId } : {}), ...query },
  });
  const urls =
    first && second
      ? await signedPhotoUrls(
          [first.member.photo_path, second.member.photo_path].filter((p) => p !== null),
        )
      : new Map<string, string>();
  const hours = first && second ? ((await getPublicConfig())?.intro_window_hours ?? 48) : 48;
  const notice = matchNotice(params.notice, undefined);
  const source = run?.run.week_start ?? runs.find((r) => r.id === runId)?.started_at;

  return (
    <div className="space-y-6">
      <PageHead
        context={
          <>
            <Link href={{ pathname: "/admin/matches", query: { city: city.code } }} className={textLink}>
              Match review
            </Link>
            {` · ${city.name} · sent at once`}
          </>
        }
        title="Introduce by hand"
      />
      {notice ? <Notice>{notice}</Notice> : null}

      {cities.data.length > 1 ? (
        <nav className="flex flex-wrap gap-2" aria-label="City">
          {cities.data.map((c) => (
            <Link
              key={c.code}
              href={{ pathname: "/admin/matches/introduce", query: { city: c.code } }}
              aria-current={c.code === city.code ? "page" : undefined}
              className={`${button.quiet} aria-[current=page]:border-ink aria-[current=page]:bg-ink aria-[current=page]:text-paper`}
            >
              {c.name}
            </Link>
          ))}
        </nav>
      ) : null}

      {!run ? (
        <Empty>
          Nobody to choose from yet. The people listed here come from matching runs that made pairs
          in {city.name}.
        </Empty>
      ) : (
        <>
          <p className="text-sm text-ink2">
            People from the run of {source ? formatDate(source) : "earlier"}
            {isTestRun(run.run.params) ? " (test members only)" : ""}. Only they can be listed here.
          </p>
          {runs.length > 1 && !first ? (
            <details className="text-sm">
              <summary className="flex min-h-11 cursor-pointer items-center side:min-h-9">
                Choose from another run
              </summary>
              <ul className="border-t border-ink">
                {runs.map((r) => (
                  <li key={r.id} className="border-b border-hairline">
                    <Link
                      href={{ pathname: "/admin/matches/introduce", query: { city: city.code, run: r.id } }}
                      aria-current={r.id === runId ? "page" : undefined}
                      className="flex min-h-11 items-center hover:bg-soft aria-[current=page]:font-semibold side:min-h-9"
                    >
                      {formatDate(r.week_start ?? r.started_at)} · {r.kind} · {r.pairs_proposed} pairs
                    </Link>
                  </li>
                ))}
              </ul>
            </details>
          ) : null}
        </>
      )}

      {run && !first ? (
        <section aria-labelledby="first">
          <h2 id="first" className={heading}>
            Who is the first person?
          </h2>
          <ul className="border-t border-ink">
            {people.map((person) => (
              <PersonRow key={person.member.id} href={to({ a: person.member.id })} member={person.member} />
            ))}
          </ul>
        </section>
      ) : null}

      {first && !second ? (
        <section aria-labelledby="second" className="space-y-3">
          <h2 id="second" className={heading}>
            Who should meet {first.member.first_name}?
          </h2>
          <p className="text-sm">
            {first.member.first_name} · {about(first.member)} ·{" "}
            <Link href={to({})} className={textLink}>
              Choose someone else
            </Link>
          </p>
          {partners.length === 0 ? (
            <Empty>Nobody else in this run could be introduced to them.</Empty>
          ) : (
            <ul className="border-t border-ink">
              {partners.map((partner) => (
                <PersonRow
                  key={partner.member.id}
                  href={to({ a: first.member.id, b: partner.member.id })}
                  member={partner.member}
                  extra={scoreWords(partner)}
                />
              ))}
            </ul>
          )}
        </section>
      ) : null}

      {first && second ? (
        <section aria-labelledby="review" className="space-y-5">
          <h2 id="review" className={heading}>
            {first.member.first_name} and {second.member.first_name}
          </h2>
          <p className="text-sm">
            {scoreWords(second).replace(/^./, (c) => c.toUpperCase())} ·{" "}
            <Link href={to({ a: first.member.id })} className={textLink}>
              Choose someone else
            </Link>
          </p>
          <div className="grid gap-6 border-t border-ink pt-3 wide:grid-cols-2">
            <ProfileCard member={first.member} url={urls.get(first.member.photo_path ?? "")} />
            <ProfileCard member={second.member} url={urls.get(second.member.photo_path ?? "")} />
          </div>
          <ActionForm key={`${first.member.id}:${second.member.id}`} action={createIntro} className="max-w-xl">
            <input type="hidden" name="city" value={city.code} />
            <input type="hidden" name="run" value={runId} />
            <input type="hidden" name="a" value={first.member.id} />
            <input type="hidden" name="b" value={second.member.id} />
            <NoteField
              name="note_for_a"
              label={`Note ${first.member.first_name} will see`}
              maxLength={NOTE_MAX}
              required
              warnUnsaved
            />
            <NoteField
              name="note_for_b"
              label={`Note ${second.member.first_name} will see`}
              maxLength={NOTE_MAX}
              required
              warnUnsaved
            />
            <label className="flex min-h-11 items-center gap-3 text-sm">
              <input type="checkbox" name="confirm" required className="size-5 shrink-0 accent-ink" />
              Send to both now. They have {hours} hours to answer, and this can&apos;t be undone.
            </label>
            <SubmitButton className={button.primary}>Send introduction</SubmitButton>
          </ActionForm>
        </section>
      ) : null}
    </div>
  );
}
