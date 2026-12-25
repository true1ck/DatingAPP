import type { Metadata } from "next";
import Link from "next/link";
import { ActionForm } from "@/components/action-form";
import { button, textLink } from "@/components/button";
import { ConfirmButton } from "@/components/confirm-button";
import { Figures } from "@/components/figures";
import { ProfileCard } from "@/components/mini-profile";
import { NoteField } from "@/components/note-field";
import { Empty, ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { SubmitButton } from "@/components/submit-button";
import {
  awaitingReview,
  BULK_APPROVE_SCORE,
  canStillSend,
  formatParts,
  holdPassed,
  holdTime,
  isTestRun,
  matchError,
  matchNotice,
  medianScore,
  noPairsWords,
  pageOf,
  peopleIn,
  runToShow,
  sameNotes,
  type MatchRun,
  type ReviewPair,
  type RunSummary,
  type SwapCandidate,
} from "@/lib/admin/matches";
import { signedPhotoUrls } from "@/lib/admin/photos";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { formatClock, formatDate, weekdayName } from "@/lib/format";
import { reviewerRoles } from "@/lib/roles";
import { getPublicConfig } from "@/lib/rpc/public";
import { createClient } from "@/lib/supabase/server";
import { approveAll, pairAction, sendNow, startRun, swapPair } from "./actions";

export const metadata: Metadata = { title: "Match review" };

function one(value: string | string[] | undefined): string | undefined {
  return typeof value === "string" ? value : undefined;
}

/** The fields an action needs to come back to this view. */
function Where({ city, run, page }: { city: string; run?: string; page: number }) {
  return (
    <>
      <input type="hidden" name="city" value={city} />
      <input type="hidden" name="run" value={run ?? ""} />
      <input type="hidden" name="page" value={String(page)} />
    </>
  );
}

/** How well the other person suits this one, with the parts of the score. */
function Fit({ name, score, parts }: { name: string; score: number | null; parts?: Record<string, number> }) {
  const detail = formatParts(parts);
  return (
    <p className="text-xs break-words text-ink2">
      Fit for {name}: {score ?? "not scored"}
      {detail ? ` (${detail})` : ""}
    </p>
  );
}

function Thumb({ url }: { url?: string }) {
  return url ? (
    // eslint-disable-next-line @next/next/no-img-element
    <img src={url} alt="" referrerPolicy="no-referrer" className="h-14 w-11 rounded-thumb bg-soft object-cover" />
  ) : (
    <span className="h-14 w-11 rounded-thumb bg-soft" />
  );
}

/** Which runs tried the engine on test members only. */
async function testRunIds(supabase: Awaited<ReturnType<typeof createClient>>, runs: RunSummary[]) {
  if (runs.length === 0) return new Set<string>();
  const { data, error } = await supabase
    .from("match_runs")
    .select("id, params")
    .in(
      "id",
      runs.map((r) => r.id),
    );
  if (error) throw new Error(`could not read runs: ${error.code}`);
  return new Set(data.filter((r) => isTestRun(r.params)).map((r) => r.id));
}

export default async function MatchesPage({ searchParams }: PageProps<"/admin/matches">) {
  await requireStaff(reviewerRoles);
  const params = await searchParams;
  const supabase = await createClient();

  const cities = await supabase
    .from("cities")
    .select("code, name, weekly_matching_open")
    .order("code");
  if (cities.error) throw new Error(`could not list cities: ${cities.error.code}`);
  const city = cities.data.find((c) => c.code === one(params.city)) ??
    cities.data.find((c) => c.code === "blr") ??
    cities.data[0] ?? { code: "blr", name: "Bengaluru", weekly_matching_open: false };

  const listed = await supabase.rpc("admin_runs", { city_code: city.code });
  if (listed.error) throw new Error(`could not list runs: ${listed.error.code}`);
  const runs = listed.data as unknown as RunSummary[];
  const tests = await testRunIds(supabase, runs);

  const runId = runToShow(runs, tests, one(params.run), params.notice === "started");
  let detail: MatchRun | null = null;
  let message = matchError(params.error);
  if (runId) {
    const loaded = await supabase.rpc("admin_match_run", { run_id: runId });
    if (loaded.error) message = matchError(rpcCode(loaded.error));
    else detail = loaded.data as unknown as MatchRun;
  }

  const pairs = detail?.pairs ?? [];
  const shown = pageOf(pairs, Number(one(params.page) ?? 1));
  const swapping = shown.items.find((p) => p.intro_id === one(params.swap));
  const keep =
    swapping && [swapping.a.id, swapping.b.id].includes(one(params.keep) ?? "")
      ? one(params.keep)
      : undefined;
  let candidates: SwapCandidate[] = [];
  if (swapping && keep) {
    const found = await supabase.rpc("admin_swap_candidates", {
      intro_id: swapping.intro_id,
      keep_id: keep,
    });
    if (found.error) message = matchError(rpcCode(found.error));
    else candidates = (found.data as unknown as SwapCandidate[]).slice(0, 10);
  }

  const urls = await signedPhotoUrls(
    shown.items.flatMap((p) => [p.a.photo_path, p.b.photo_path]).filter((p) => p !== null),
  );
  const link = (query: Record<string, string>) => ({
    pathname: "/admin/matches",
    query: { city: city.code, ...(runId ? { run: runId } : {}), ...query },
  });
  const unsent = (p: ReviewPair) => ["proposed", "approved", "held"].includes(p.status);
  const where = <Where city={city.code} run={runId} page={shown.page} />;
  const notice = matchNotice(params.notice, params.n);

  const waiting = pairs.filter((p) => p.status === "proposed").length;
  const approved = pairs.filter((p) => p.status === "approved").length;
  const median = medianScore(pairs);
  const week = detail?.run.week_start;
  const current = week ? canStillSend(week, new Date()) : false;
  const settings = await getPublicConfig();
  const dropTime = settings?.drop_time ?? "20:00";
  const dropDay = weekdayName(settings?.drop_weekday ?? 4);
  const confirmHref = link({ page: String(shown.page), confirm: "send" });
  const sendWarning = `${approved} approved ${approved === 1 ? "introduction goes" : "introductions go"} to members at once. This can't be undone.${
    week && !holdPassed(week, dropTime, new Date())
      ? ` Pairs you approve after this still go out at ${formatClock(dropTime)}.`
      : ""
  }`;
  const elsewhere = awaitingReview(runs).filter((r) => r.id !== runId);
  const inPairs = new Map(peopleIn(pairs).map((p) => [p.member.id, p.paired.length]));
  const who = (m: ReviewPair["a"]) => `${m.first_name} (${m.age}, ${m.area ?? "no area"})`;
  const weekRun = await supabase.rpc("admin_week_run", { city_code: city.code });
  if (weekRun.error) throw new Error(`admin_week_run failed: ${weekRun.error.code}`);
  const thisWeek = weekRun.data as { week_start: string; run_id: string | null };
  const unmatched = await supabase.rpc("admin_unmatched", { city_code: city.code });
  if (unmatched.error) throw new Error(`admin_unmatched failed: ${unmatched.error.code}`);
  const nobody = (unmatched.data as unknown[]).length;
  const statusOf = (id?: string | null) => runs.find((r) => r.id === id)?.status;

  return (
    <div className="space-y-6">
      <PageHead
        context={[
          city.name,
          week ? `week of ${formatDate(week)}` : null,
          runId && tests.has(runId) ? "test run: test members only" : null,
        ]
          .filter(Boolean)
          .join(" · ")}
        title="Match review"
        actions={
          <form action={startRun} className="flex flex-wrap gap-2">
            {where}
            <SubmitButton name="kind" value="weekly" className={button.quiet}>
              Run this week&apos;s matching
            </SubmitButton>
            <SubmitButton name="kind" value="manual" className={button.quiet}>
              Extra run
            </SubmitButton>
            <SubmitButton name="kind" value="test" className={button.quiet}>
              Test run
            </SubmitButton>
            <Link
              href={{ pathname: "/admin/matches/introduce", query: { city: city.code } }}
              className={button.quiet}
            >
              Introduce by hand
            </Link>
          </form>
        }
      />
      <p className="max-w-prose text-xs text-ink2">
        {thisWeek.run_id
          ? `The run for ${formatDate(thisWeek.week_start)} ${statusOf(thisWeek.run_id) === "running" ? "is being made" : "has been made"}. `
          : runId && tests.has(runId)
            ? `No run for members yet for ${formatDate(thisWeek.week_start)}; the one shown is a test run. `
            : `No run yet for ${formatDate(thisWeek.week_start)}. `}
        Extra run: another round now, for people approved or left over since. Test run: test members
        only; nothing reaches a real member.
      </p>
      {/* The times the server keeps, said before there is a run to review. */}
      <p className="max-w-prose text-sm">
        Each {dropDay}, pairs still waiting for review at {formatClock(holdTime(dropTime))} India
        time are held and not sent. Approved ones go out at {formatClock(dropTime)}.
      </p>
      {message ? <ErrorNotice>{message}</ErrorNotice> : null}
      {notice ? <Notice>{notice}</Notice> : null}
      {elsewhere.map((r) => (
        <Notice key={r.id}>
          {r.waiting} {r.waiting === 1 ? "pair" : "pairs"} in the {tests.has(r.id) ? "test" : r.kind}{" "}
          run of {formatDate(r.week_start ?? r.started_at)} still{" "}
          {r.waiting === 1 ? "needs" : "need"} review.{" "}
          <Link
            href={{ pathname: "/admin/matches", query: { city: city.code, run: r.id } }}
            className={textLink}
          >
            Open that run
          </Link>
        </Notice>
      ))}
      {nobody > 0 ? (
        <p className="text-sm">
          {nobody >= 100 ? "100 or more members have" : nobody === 1 ? "1 member has" : `${nobody} members have`}{" "}
          had no introduction in 7 days.{" "}
          <Link href={{ pathname: "/admin/matches/introduce", query: { city: city.code } }} className={textLink}>
            See who, and introduce them by hand
          </Link>
        </p>
      ) : null}

      {cities.data.length > 1 ? (
        <nav className="flex flex-wrap gap-2" aria-label="City">
          {cities.data.map((c) => (
            <Link
              key={c.code}
              href={{ pathname: "/admin/matches", query: { city: c.code } }}
              aria-current={c.code === city.code ? "page" : undefined}
              className={`${button.quiet} aria-[current=page]:border-ink aria-[current=page]:bg-ink aria-[current=page]:text-paper`}
            >
              {c.name}
            </Link>
          ))}
        </nav>
      ) : null}

      {city.weekly_matching_open ? null : (
        <Notice>
          Weekly matching isn&apos;t open in {city.name}, so a run finds nobody to pair there.
        </Notice>
      )}
      {runs.length === 0 ? <Empty>No runs yet.</Empty> : null}
      {runs.length > 1 ? (
        <details className="text-sm">
          <summary className="flex min-h-11 cursor-pointer items-center side:min-h-9">
            Other runs ({runs.length - 1})
          </summary>
          <ul className="border-t border-ink">
            {runs.map((r) => (
              <li key={r.id} className="border-b border-hairline">
                <Link
                  href={{ pathname: "/admin/matches", query: { city: city.code, run: r.id } }}
                  aria-current={r.id === runId ? "page" : undefined}
                  className="flex min-h-11 items-center hover:bg-soft aria-[current=page]:font-semibold side:min-h-9"
                >
                  {formatDate(r.week_start ?? r.started_at)} · {tests.has(r.id) ? "test" : r.kind} ·{" "}
                  {r.status} · {r.pairs_proposed ?? 0} pairs
                  {r.waiting > 0 ? ` · ${r.waiting} to review` : ""}
                </Link>
              </li>
            ))}
          </ul>
        </details>
      ) : null}

      {detail ? (
        <section aria-label="This run" className="space-y-5">
          {statusOf(runId) === "failed" ? (
            <ErrorNotice>This run failed. Start it again, and look at the alerts.</ErrorNotice>
          ) : null}
          {statusOf(runId) === "running" ? (
            <Notice>This run is still being made. Reload in a minute.</Notice>
          ) : null}
          {current && waiting > 0 && week ? (
            <Notice>
              {waiting} {waiting === 1 ? "pair is" : "pairs are"} still waiting for review.{" "}
              {holdPassed(week, dropTime, new Date())
                ? "The cut-off has passed for this run, so nothing holds or sends it by itself: approve what should go and use Send approved now."
                : `Any left at ${formatClock(holdTime(dropTime))} on ${formatDate(week)} are held and not sent; approved ones go out at ${formatClock(dropTime)}.`}
            </Notice>
          ) : null}
          <Figures
            items={[
              { value: detail.run.pool_size ?? 0, label: "members in the pool" },
              { value: pairs.length, label: "pairs" },
              { value: waiting, label: "to review", urgent: current && waiting > 0 },
              { value: approved, label: "approved" },
              { value: median === null ? "–" : median.toFixed(2), label: "median score" },
            ]}
          />

          {waiting > 0 || approved > 0 ? (
            <div className="flex flex-wrap gap-2">
              {waiting > 0 ? (
                <form action={approveAll}>
                  {where}
                  <SubmitButton className={button.quiet}>
                    Approve all at {BULK_APPROVE_SCORE} or above
                  </SubmitButton>
                </form>
              ) : null}
              {approved > 0 ? (
                <ConfirmButton
                  href={`/admin/matches?${new URLSearchParams(confirmHref.query)}`}
                  label="Send approved now"
                  title="Send now?"
                  confirmLabel="Yes, send"
                  action={sendNow}
                  className={button.primary}
                >
                  {where}
                  <p>{sendWarning}</p>
                </ConfirmButton>
              ) : null}
            </div>
          ) : null}

          {params.confirm === "send" && approved > 0 ? (
            <form action={sendNow} className="space-y-3 border-y border-t-ink border-b-hairline py-4">
              {where}
              <p>{sendWarning}</p>
              <div className="flex gap-2">
                <SubmitButton className={button.primary}>Yes, send</SubmitButton>
                <Link href={link({ page: String(shown.page) })} className={button.quiet}>
                  Cancel
                </Link>
              </div>
            </form>
          ) : null}

          {pairs.length === 0 && statusOf(runId) !== "running" ? (
            <Empty>This run proposed no pairs. {noPairsWords(detail.run)}</Empty>
          ) : null}
          <div className={pairs.length > 0 ? "border-t border-ink" : ""}>
            {shown.items.map((p) => (
              <article key={p.intro_id} className="space-y-3 border-b border-hairline py-5">
                <div className="flex items-center gap-3">
                  <span className="flex shrink-0 gap-1" aria-hidden="true">
                    <Thumb url={urls.get(p.a.photo_path ?? "")} />
                    <Thumb url={urls.get(p.b.photo_path ?? "")} />
                  </span>
                  <h2 className="min-w-0 flex-1 font-serif text-[24px] leading-tight break-words">
                    {p.a.first_name} and {p.b.first_name} · {p.status}
                    <span
                      className={`block font-sans text-xs ${(p.final ?? 1) < 0.7 ? "text-accent-text" : "text-ink2"}`}
                    >
                      {who(p.a)} and {who(p.b)} · match score {p.final ?? "not scored"}
                      {[p.a, p.b]
                        .filter((m) => (inPairs.get(m.id) ?? 0) > 1)
                        .map((m) => ` · ${m.first_name} is in ${inPairs.get(m.id)} pairs of this run`)
                        .join("")}
                    </span>
                    {p.is_explore ? (
                      <span className="block font-sans text-xs text-ink2">
                        Outside their usual taste
                      </span>
                    ) : null}
                  </h2>
                </div>

                {unsent(p) && sameNotes(p) ? (
                  <p className="text-xs text-accent-text">
                    Both notes are the same. Make each about the other person before approving.
                  </p>
                ) : null}
                <ActionForm
                  // Starts clean once something about the pair has changed.
                  key={`${p.status}:${p.note_for_a ?? ""}:${p.note_for_b ?? ""}`}
                  action={pairAction}
                  className="space-y-3"
                >
                  {where}
                  <input type="hidden" name="intro_id" value={p.intro_id} />
                  <div className="grid gap-x-4 gap-y-2 wide:grid-cols-2">
                    {[
                      { name: "note_for_a", to: p.a, note: p.note_for_a },
                      { name: "note_for_b", to: p.b, note: p.note_for_b },
                    ].map((field) => (
                      <NoteField
                        // A rewritten note must replace what the box shows.
                        key={`${field.name}:${field.note ?? ""}`}
                        name={field.name}
                        label={`Note ${field.to.first_name} will see`}
                        defaultValue={field.note ?? ""}
                        maxLength={220}
                        readOnly={!unsent(p)}
                        warnUnsaved
                      />
                    ))}
                  </div>
                  {unsent(p) ? (
                    <div className="flex flex-wrap gap-2">
                      <SubmitButton name="action" value="approve" className={button.quiet}>
                        Approve
                      </SubmitButton>
                      <SubmitButton name="action" value="hold" className={button.quiet}>
                        Hold
                      </SubmitButton>
                      <SubmitButton name="action" value="edit_note" className={button.quiet}>
                        Save notes
                      </SubmitButton>
                      <SubmitButton name="action" value="rewrite" className={button.quiet}>
                        Write new notes
                      </SubmitButton>
                      {[p.a, p.b].map((m) => (
                        <Link
                          key={m.id}
                          href={link({ page: String(shown.page), swap: p.intro_id, keep: m.id })}
                          scroll={false}
                          className={button.quiet}
                        >
                          Swap {m.id === p.a.id ? p.b.first_name : p.a.first_name} out
                        </Link>
                      ))}
                    </div>
                  ) : null}
                </ActionForm>

                {swapping?.intro_id === p.intro_id && keep ? (
                  <ul className="border-t border-ink" aria-label="Swap candidates">
                    {candidates.length === 0 ? (
                      <li className="py-2 text-sm">Nobody else scored for this run.</li>
                    ) : null}
                    {candidates.map((c) => (
                      <li key={c.member.id} className="border-b border-hairline py-2">
                        <form action={swapPair} className="flex flex-wrap items-center gap-3">
                          {where}
                          <input type="hidden" name="intro_id" value={p.intro_id} />
                          <input type="hidden" name="keep_id" value={keep} />
                          <input type="hidden" name="swap_with" value={c.member.id} />
                          <span className="min-w-0 flex-1 text-sm break-words">
                            {c.member.first_name}, {c.member.age} · {c.member.area ?? "no area"} ·
                            score {c.final}
                            {c.at_cap ? " · already at this week's limit" : ""}
                          </span>
                          <SubmitButton disabled={c.at_cap} className={button.quiet}>
                            Put in
                          </SubmitButton>
                        </form>
                      </li>
                    ))}
                  </ul>
                ) : null}

                <details>
                  <summary className="flex min-h-11 cursor-pointer items-center text-sm side:min-h-9">
                    <span className={textLink}>Compare profiles</span>
                  </summary>
                  <div className="grid gap-6 pt-3 wide:grid-cols-2">
                    <div className="space-y-2">
                      <ProfileCard member={p.a} url={urls.get(p.a.photo_path ?? "")} />
                      <Fit name={p.a.first_name} score={p.score_ab} parts={p.parts?.ab} />
                    </div>
                    <div className="space-y-2">
                      <ProfileCard member={p.b} url={urls.get(p.b.photo_path ?? "")} />
                      <Fit name={p.b.first_name} score={p.score_ba} parts={p.parts?.ba} />
                    </div>
                  </div>
                  <Link
                    href={`/admin/matches/pair/${p.intro_id}`}
                    className={`${textLink} inline-flex min-h-11 items-center text-sm side:min-h-9`}
                  >
                    Full profiles side by side
                  </Link>
                </details>
              </article>
            ))}
          </div>

          {shown.pages > 1 ? (
            <nav className="flex items-center gap-3" aria-label="Pages">
              {shown.page > 1 ? (
                <Link href={link({ page: String(shown.page - 1) })} className={button.quiet}>
                  Previous
                </Link>
              ) : null}
              <span className="text-sm text-ink2">
                Page {shown.page} of {shown.pages}
              </span>
              {shown.page < shown.pages ? (
                <Link href={link({ page: String(shown.page + 1) })} className={button.quiet}>
                  Next
                </Link>
              ) : null}
            </nav>
          ) : null}
        </section>
      ) : null}
    </div>
  );
}
