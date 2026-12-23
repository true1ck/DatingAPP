import Link from "next/link";
import {
  BULK_APPROVE_SCORE,
  formatParts,
  matchError,
  matchNotice,
  pageOf,
  type MatchRun,
  type MiniProfile,
  type ReviewPair,
  type SwapCandidate,
} from "@/lib/admin/matches";
import { signedPhotoUrls } from "@/lib/admin/photos";
import { requireStaff } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";
import { approveAll, pairAction, rewriteNotes, sendNow, startRun } from "./actions";

const button = "rounded border px-3 py-1";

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

function Member({ member, url }: { member: MiniProfile; url?: string }) {
  return (
    <div className="space-y-1">
      <h3 className="font-semibold">
        {member.first_name}, {member.age} · {member.gender} · {member.area ?? "no area"}
      </h3>
      <p>{[member.job_title, member.intent?.replaceAll("_", " ")].filter(Boolean).join(" · ")}</p>
      {url ? (
        // Not next/image: its server-side cache would keep private photos.
        // eslint-disable-next-line @next/next/no-img-element
        <img src={url} alt={`Photo of ${member.first_name}`} className="h-40 w-auto" />
      ) : null}
      <dl>
        {member.prompts.map((prompt) => (
          <div key={prompt.question}>
            <dt className="text-sm">{prompt.question}</dt>
            <dd>{prompt.answer}</dd>
          </div>
        ))}
      </dl>
    </div>
  );
}

export default async function MatchesPage({ searchParams }: PageProps<"/admin/matches">) {
  await requireStaff();
  const params = await searchParams;
  const supabase = await createClient();

  const cities = await supabase.from("cities").select("code, name").order("code");
  if (cities.error) throw new Error(`could not list cities: ${cities.error.code}`);
  const city = cities.data.find((c) => c.code === one(params.city))?.code ?? "blr";
  const runs = await supabase
    .from("match_runs")
    .select("id, kind, week_start, status, pairs_proposed, started_at")
    .eq("city_code", city)
    .order("started_at", { ascending: false })
    .limit(10);
  if (runs.error) throw new Error(`could not list runs: ${runs.error.code}`);

  const runId = runs.data.find((r) => r.id === one(params.run))?.id ?? runs.data[0]?.id;
  let detail: MatchRun | null = null;
  let message = matchError(params.error);
  if (runId) {
    const loaded = await supabase.rpc("admin_match_run", { run_id: runId });
    if (loaded.error) message = matchError(loaded.error.message);
    else detail = loaded.data as unknown as MatchRun;
  }

  const shown = pageOf(detail?.pairs ?? [], Number(one(params.page) ?? 1));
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
    if (found.error) message = matchError(found.error.message);
    else candidates = (found.data as unknown as SwapCandidate[]).slice(0, 10);
  }

  const urls = await signedPhotoUrls(
    shown.items.flatMap((p) => [p.a.photo_path, p.b.photo_path]).filter((p) => p !== null),
  );
  const link = (query: Record<string, string>) => ({
    pathname: "/admin/matches",
    query: { city, ...(runId ? { run: runId } : {}), ...query },
  });
  const unsent = (p: ReviewPair) => ["proposed", "approved", "held"].includes(p.status);
  const where = <Where city={city} run={runId} page={shown.page} />;
  const notice = matchNotice(params.notice, params.n);

  return (
    <main className="space-y-6">
      <h1 className="text-2xl font-semibold">Match review</h1>
      {message ? <p role="alert">{message}</p> : null}
      {notice ? <p role="status">{notice}</p> : null}

      <nav className="flex gap-3" aria-label="City">
        {cities.data.map((c) => (
          <Link
            key={c.code}
            href={{ pathname: "/admin/matches", query: { city: c.code } }}
            aria-current={c.code === city ? "page" : undefined}
          >
            {c.name}
          </Link>
        ))}
      </nav>

      <form action={startRun} className="flex gap-2">
        {where}
        <button name="kind" value="weekly" className={button}>
          Run this week&apos;s matching
        </button>
        <button name="kind" value="manual" className={button}>
          Extra run
        </button>
      </form>

      <ul>
        {runs.data.map((r) => (
          <li key={r.id}>
            <Link
              href={{ pathname: "/admin/matches", query: { city, run: r.id } }}
              aria-current={r.id === runId ? "page" : undefined}
            >
              {r.week_start ?? r.started_at.slice(0, 10)} · {r.kind} · {r.status} ·{" "}
              {r.pairs_proposed ?? 0} pairs
            </Link>
          </li>
        ))}
        {runs.data.length === 0 ? <li>No runs yet.</li> : null}
      </ul>

      {detail ? (
        <section className="space-y-4">
          <p>
            Pool {detail.run.pool_size ?? 0} · {detail.run.pairs_considered ?? 0} pairs considered ·{" "}
            {detail.pairs.filter((p) => p.status === "proposed").length} waiting for review ·{" "}
            {detail.pairs.filter((p) => p.status === "approved").length} approved
          </p>
          <div className="flex gap-2">
            <form action={approveAll}>
              {where}
              <button className={button}>Approve all at {BULK_APPROVE_SCORE} or above</button>
            </form>
            <form action={sendNow}>
              {where}
              <button className={button}>Send approved now</button>
            </form>
          </div>

          {shown.items.map((p) => (
            <article key={p.intro_id} className="space-y-3 rounded border p-4">
              <h2>
                {p.a.first_name} and {p.b.first_name} · {p.status} · score {p.final ?? "?"}
                {p.is_explore ? " · outside usual taste" : ""}
              </h2>
              <div className="grid gap-4 md:grid-cols-2">
                <div>
                  <Member member={p.a} url={urls.get(p.a.photo_path ?? "")} />
                  <p className="text-sm">
                    Fit for {p.a.first_name}: {p.score_ab ?? "?"} ({formatParts(p.parts?.ab)})
                  </p>
                </div>
                <div>
                  <Member member={p.b} url={urls.get(p.b.photo_path ?? "")} />
                  <p className="text-sm">
                    Fit for {p.b.first_name}: {p.score_ba ?? "?"} ({formatParts(p.parts?.ba)})
                  </p>
                </div>
              </div>

              <form action={pairAction} className="space-y-2">
                {where}
                <input type="hidden" name="intro_id" value={p.intro_id} />
                {[
                  { name: "note_for_a", to: p.a, note: p.note_for_a },
                  { name: "note_for_b", to: p.b, note: p.note_for_b },
                ].map((field) => (
                  <label key={field.name} className="block">
                    Note {field.to.first_name} will see
                    <textarea
                      // A rewritten note must replace what the box shows.
                      key={field.note ?? ""}
                      name={field.name}
                      defaultValue={field.note ?? ""}
                      maxLength={220}
                      readOnly={!unsent(p)}
                      className="block w-full rounded border p-2"
                    />
                  </label>
                ))}
                {unsent(p) ? (
                  <div className="flex flex-wrap gap-2">
                    <button name="action" value="approve" className={button}>
                      Approve
                    </button>
                    <button name="action" value="hold" className={button}>
                      Hold
                    </button>
                    <button name="action" value="edit_note" className={button}>
                      Save notes
                    </button>
                    <button formAction={rewriteNotes} className={button}>
                      Write new notes
                    </button>
                    {[p.a, p.b].map((m) => (
                      <Link
                        key={m.id}
                        href={link({ page: String(shown.page), swap: p.intro_id, keep: m.id })}
                        className={button}
                      >
                        Swap {m.id === p.a.id ? p.b.first_name : p.a.first_name} out
                      </Link>
                    ))}
                  </div>
                ) : null}
              </form>

              {swapping?.intro_id === p.intro_id && keep ? (
                <ul className="space-y-2" aria-label="Swap candidates">
                  {candidates.length === 0 ? <li>Nobody else scored for this run.</li> : null}
                  {candidates.map((c) => (
                    <li key={c.member.id}>
                      <form action={pairAction} className="flex items-center gap-2">
                        {where}
                        <input type="hidden" name="intro_id" value={p.intro_id} />
                        <input type="hidden" name="keep_id" value={keep} />
                        <input type="hidden" name="swap_with" value={c.member.id} />
                        <span>
                          {c.member.first_name}, {c.member.age} · {c.member.area ?? "no area"} ·
                          score {c.final}
                          {c.at_cap ? " · already at this week's limit" : ""}
                        </span>
                        <button name="action" value="swap" disabled={c.at_cap} className={button}>
                          Put in
                        </button>
                      </form>
                    </li>
                  ))}
                </ul>
              ) : null}
            </article>
          ))}

          {shown.pages > 1 ? (
            <nav className="flex gap-3" aria-label="Pages">
              {shown.page > 1 ? (
                <Link href={link({ page: String(shown.page - 1) })}>Previous</Link>
              ) : null}
              <span>
                Page {shown.page} of {shown.pages}
              </span>
              {shown.page < shown.pages ? (
                <Link href={link({ page: String(shown.page + 1) })}>Next</Link>
              ) : null}
            </nav>
          ) : null}
        </section>
      ) : null}
    </main>
  );
}
