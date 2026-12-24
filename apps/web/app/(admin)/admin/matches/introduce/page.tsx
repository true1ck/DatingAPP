import type { Metadata } from "next";
import Link from "next/link";
import { ActionForm } from "@/components/action-form";
import { button, input, textLink } from "@/components/button";
import { ProfileCard } from "@/components/mini-profile";
import { NoteField } from "@/components/note-field";
import { ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { SubmitButton } from "@/components/submit-button";
import {
  isTestRun,
  matchError,
  matchNotice,
  nameQuery,
  partnersFor,
  peopleIn,
  wantsWords,
  type MatchRun,
  type MiniProfile,
  type Partner,
  type RunSummary,
  type SwapCandidate,
  type Unmatched,
  type Wants,
} from "@/lib/admin/matches";
import { signedPhotoUrls } from "@/lib/admin/photos";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { formatDate, words } from "@/lib/format";
import { reviewerRoles } from "@/lib/roles";
import { getPublicConfig } from "@/lib/rpc/public";
import { createClient } from "@/lib/supabase/server";
import { createIntro } from "./actions";

export const metadata: Metadata = { title: "Introduce by hand" };

/** The longest note the database takes (`intro_note_max_chars`). */
const NOTE_MAX = 220;
/** The most names one search gives back. */
const SEARCH_MAX = 25;

const one = (value: string | string[] | undefined) =>
  typeof value === "string" ? value : undefined;

const about = (member: MiniProfile) =>
  [member.age, member.gender, member.area ?? "no area", member.job_title]
    .filter(Boolean)
    .join(" · ");

const heading = "mb-2 font-serif text-[28px] leading-tight";
const listName = "pt-2 text-xs font-medium text-ink2";

type Query = Record<string, string>;
type To = (query: Query) => { pathname: string; query: Query };

function PersonRow({
  href,
  name,
  details,
  extra,
  wants,
}: {
  href: ReturnType<To>;
  name: string;
  details: string;
  extra?: string;
  wants?: Wants;
}) {
  const row = (
    <>
      <span className="min-w-0 font-medium break-words">{name}</span>
      <span className="text-sm text-ink2">{[details, wantsWords(wants)].filter(Boolean).join(" · ")}</span>
      {wants?.problem ? <span className="w-full text-sm text-danger">{wants.problem}</span> : null}
      {extra ? <span className="ml-auto text-sm text-ink2">{extra}</span> : null}
    </>
  );
  const layout = "flex min-h-11 flex-wrap items-baseline gap-x-3 py-2";
  return (
    <li className="border-b border-hairline">
      {wants?.problem ? (
        // Not offered: the database would refuse them after the notes were written.
        <div className={layout}>{row}</div>
      ) : (
        <Link href={href} className={`${layout} hover:bg-soft`}>
          {row}
        </Link>
      )}
    </li>
  );
}

/** Looks any member up by first name. A plain form, so it works without scripts. */
function FindByName({
  hidden,
  name,
  found,
  city,
  choose,
  wants,
}: {
  hidden: Query;
  name: string | null;
  found: MiniProfile[] | null;
  city: string;
  choose: (id: string) => ReturnType<To>;
  wants: Record<string, Wants>;
}) {
  return (
    <div className="space-y-2">
      <form action="/admin/matches/introduce" className="flex max-w-xl items-end gap-2">
        {Object.entries(hidden).map(([key, value]) => (
          <input key={key} type="hidden" name={key} value={value} />
        ))}
        <div className="min-w-0 flex-1">
          <label htmlFor="q" className="mb-1 block text-xs font-medium text-ink2">
            Find any member by first name
          </label>
          <input
            key={name ?? ""}
            id="q"
            name="q"
            type="search"
            required
            minLength={2}
            maxLength={40}
            pattern="[^0-9]*"
            title="A first name, without numbers"
            defaultValue={name ?? ""}
            className={input}
          />
        </div>
        <button type="submit" className={button.quiet}>
          Find
        </button>
      </form>
      {found ? (
        <>
          {found.length > 0 ? (
            <>
              <p className={listName}>Found by name</p>
              <ul aria-label="Found by name" className="border-t border-ink">
                {found.map((member) => (
                  <PersonRow
                    key={member.id}
                    href={choose(member.id)}
                    name={member.first_name}
                    details={about(member)}
                    wants={wants[member.id]}
                  />
                ))}
              </ul>
            </>
          ) : null}
          <p role="status" className="text-sm text-ink2">
            {found.length === 0
              ? `Nobody who can be introduced in ${city} has a first name that starts with that. `
              : ""}
            {found.length >= SEARCH_MAX ? "Only the first 25 are shown: type more of the name." : ""}
          </p>
        </>
      ) : null}
    </div>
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

  /** Someone found by name needn't be in a run. The database logs each look. */
  const lookUp = async (id: string | undefined) => {
    if (!id || !isUuid(id)) return undefined;
    const { data, error } = await supabase.rpc("admin_match_member", { user_id: id });
    if (error || !data) return undefined;
    const member = data as unknown as MiniProfile & { city_code: string };
    return member.city_code === city.code ? member : undefined;
  };

  const inRun = people.find((p) => p.member.id === one(params.a));
  const first = inRun?.member ?? (await lookUp(one(params.a)));

  let partners: Partner[] = [];
  if (inRun) {
    const scored = await supabase.rpc("admin_swap_candidates", {
      intro_id: inRun.intro_id,
      keep_id: inRun.member.id,
    });
    if (scored.error) return <ErrorNotice>{matchError(rpcCode(scored.error))}</ErrorNotice>;
    partners = partnersFor(inRun, scored.data as unknown as SwapCandidate[], people);
  } else if (first) {
    partners = people
      .filter((p) => p.member.id !== first.id)
      .map((p) => ({ member: p.member, score: null, at_cap: false }));
  }
  let second = partners.find((p) => p.member.id === one(params.b));
  if (first && !second && one(params.b) !== first.id) {
    const member = await lookUp(one(params.b));
    if (member) second = { member, score: null, at_cap: false };
  }

  const name = second ? null : nameQuery(params.q);
  let found: MiniProfile[] | null = null;
  if (name) {
    const searched = await supabase.rpc("admin_match_search", { q: name, city_code: city.code });
    if (searched.error) return <ErrorNotice>{matchError(rpcCode(searched.error))}</ErrorNotice>;
    found = (searched.data as unknown as MiniProfile[]).filter((m) => m.id !== first?.id);
  }

  let waiting: Unmatched[] = [];
  if (!first) {
    const unmatched = await supabase.rpc("admin_unmatched", { city_code: city.code });
    if (unmatched.error) return <ErrorNotice>{matchError(rpcCode(unmatched.error))}</ErrorNotice>;
    waiting = unmatched.data as unknown as Unmatched[];
  }

  // Everyone this member could be introduced to, with or without a run.
  let suggested: MiniProfile[] = [];
  if (first && !second) {
    const asked = await supabase.rpc("admin_hand_candidates", { user_id: first.id });
    if (asked.error) return <ErrorNotice>{matchError(rpcCode(asked.error))}</ErrorNotice>;
    const listed = new Set(partners.map((p) => p.member.id));
    suggested = (asked.data as unknown as MiniProfile[]).filter((m) => !listed.has(m.id));
  }
  const shownIds = [
    // The first is named at every step, with what they want, not only once a second is chosen.
    ...(first ? [first] : []),
    ...(second ? [second.member] : []),
    ...partners.map((p) => p.member),
    ...suggested,
    ...(found ?? []),
    ...waiting,
    ...(first ? [] : people.map((p) => p.member)),
  ].map((m) => m.id);
  const told = await supabase.rpc("admin_match_wants", {
    user_ids: [...new Set(shownIds)],
    with_id: first?.id,
  });
  if (told.error) return <ErrorNotice>{matchError(rpcCode(told.error))}</ErrorNotice>;
  const wants = told.data as unknown as Record<string, Wants>;
  const problem = first && second ? wants[second.member.id]?.problem : null;
  // Those who could meet first.
  const fit = (id: string) => (wants[id]?.problem ? 1 : 0);
  partners = [...partners].sort((a, b) => fit(a.member.id) - fit(b.member.id));

  const base: Query = { city: city.code, ...(runId ? { run: runId } : {}) };
  const to: To = (query) => ({ pathname: "/admin/matches/introduce", query: { ...base, ...query } });
  const urls =
    first && second
      ? await signedPhotoUrls(
          [first.photo_path, second.member.photo_path].filter((p) => p !== null),
        )
      : new Map<string, string>();
  const hours = first && second ? ((await getPublicConfig())?.intro_window_hours ?? 48) : 48;
  const notice = matchNotice(params.notice, undefined);
  const source = run?.run.week_start ?? runs.find((r) => r.id === runId)?.started_at;
  const fromRun = run
    ? `the run of ${source ? formatDate(source) : "earlier"}${isTestRun(run.run.params) ? " (test members only)" : ""}`
    : null;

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

      {fromRun ? (
        <p className="text-sm text-ink2">
          The list from the run is from {fromRun}. Find anyone else by name.
        </p>
      ) : null}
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

      {!first ? (
        <section aria-labelledby="first" className="space-y-3">
          <h2 id="first" className={heading}>
            Who is the first person?
          </h2>
          <FindByName
            hidden={base}
            name={name}
            found={found}
            city={city.name}
            choose={(id) => to({ a: id })}
            wants={wants}
          />
          {waiting.length > 0 ? (
            <>
              <p className={listName}>No introduction in 7 days, longest waiting first</p>
              <ul aria-label="No introduction in 7 days" className="border-t border-ink">
                {waiting.map((member) => (
                  <PersonRow
                    key={member.id}
                    href={to({ a: member.id })}
                    name={member.first_name}
                    details={[member.age, words(member.gender), member.area ?? "no area"].join(" · ")}
                    wants={wants[member.id]}
                    extra={
                      member.last_intro_at
                        ? `last introduced ${formatDate(member.last_intro_at)}`
                        : `never introduced, joined ${formatDate(member.joined_at)}`
                    }
                  />
                ))}
              </ul>
            </>
          ) : null}
          {people.length > 0 ? <p className={listName}>From the run</p> : null}
          {people.length > 0 ? (
            <ul aria-label="From the run" className="border-t border-ink">
              {people.map((person) => (
                <PersonRow
                  key={person.member.id}
                  href={to({ a: person.member.id })}
                  name={person.member.first_name}
                  details={about(person.member)}
                  wants={wants[person.member.id]}
                />
              ))}
            </ul>
          ) : null}
        </section>
      ) : null}

      {first && !second ? (
        <section aria-labelledby="second" className="space-y-3">
          <h2 id="second" className={heading}>
            Who should meet {first.first_name}?
          </h2>
          <p className="text-sm">
            {[first.first_name, about(first), wantsWords(wants[first.id])].filter(Boolean).join(" · ")} ·{" "}
            <Link href={to({})} className={textLink}>
              Choose someone else
            </Link>
          </p>
          <FindByName
            hidden={{ ...base, a: first.id }}
            name={name}
            found={found}
            city={city.name}
            choose={(id) => to({ a: first.id, b: id })}
            wants={wants}
          />
          {suggested.length > 0 ? (
            <>
              <p className={listName}>Could be introduced, longest without one first</p>
              <ul aria-label="Could be introduced" className="border-t border-ink">
                {suggested.map((member) => (
                  <PersonRow
                    key={member.id}
                    href={to({ a: first.id, b: member.id })}
                    name={member.first_name}
                    details={about(member)}
                    wants={wants[member.id]}
                  />
                ))}
              </ul>
            </>
          ) : null}
          {partners.length > 0 ? <p className={listName}>From the run</p> : null}
          {partners.length > 0 ? (
            <ul aria-label="From the run" className="border-t border-ink">
              {partners.map((partner) => (
                <PersonRow
                  key={partner.member.id}
                  href={to({ a: first.id, b: partner.member.id })}
                  name={partner.member.first_name}
                  details={about(partner.member)}
                  extra={scoreWords(partner)}
                  wants={wants[partner.member.id]}
                />
              ))}
            </ul>
          ) : null}
        </section>
      ) : null}

      {first && second ? (
        <section aria-labelledby="review" className="space-y-5">
          <h2 id="review" className={heading}>
            {first.first_name} and {second.member.first_name}
          </h2>
          <p className="text-sm">
            {scoreWords(second).replace(/^./, (c) => c.toUpperCase())} ·{" "}
            <Link href={to({ a: first.id })} className={textLink}>
              Choose someone else
            </Link>
          </p>
          {problem ? <ErrorNotice>{problem} They can&apos;t be introduced.</ErrorNotice> : null}
          <div className="grid gap-6 border-t border-ink pt-3 wide:grid-cols-2">
            <div className="space-y-2">
              <ProfileCard member={first} url={urls.get(first.photo_path ?? "")} />
              <p className="text-sm text-ink2">{wantsWords(wants[first.id])}</p>
            </div>
            <div className="space-y-2">
              <ProfileCard member={second.member} url={urls.get(second.member.photo_path ?? "")} />
              <p className="text-sm text-ink2">{wantsWords(wants[second.member.id])}</p>
            </div>
          </div>
          {problem ? null : (
          <ActionForm key={`${first.id}:${second.member.id}`} action={createIntro} className="max-w-xl">
            <input type="hidden" name="city" value={city.code} />
            <input type="hidden" name="run" value={runId ?? ""} />
            <input type="hidden" name="a" value={first.id} />
            <input type="hidden" name="b" value={second.member.id} />
            <NoteField
              name="note_for_a"
              label={`Note ${first.first_name} will see`}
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
          )}
        </section>
      ) : null}
    </div>
  );
}
