import type { Metadata } from "next";
import Link from "next/link";
import { button, textLink } from "@/components/button";
import { Figures } from "@/components/figures";
import { Empty, ErrorNotice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import {
  answerWords,
  beforeParam,
  viewParam,
  type FeedbackPage,
  type FeedbackView,
} from "@/lib/admin/feedback";
import { formatParts } from "@/lib/admin/matches";
import { requireStaff } from "@/lib/auth";
import { errorText, rpcCode } from "@/lib/errors";
import { formatDate, formatDateTime } from "@/lib/format";
import { safetyRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = { title: "Date feedback" };

const views: { view: FeedbackView; label: string; says: string }[] = [
  {
    view: "matching",
    label: "For matching",
    says: "Answers from members who said yes to research on improving matching. Read them each week and adjust the weights under Settings.",
  },
  {
    view: "concerns",
    label: "Concerns",
    says: "Anyone who did not feel safe or said the other person was not as their profile. Use these to keep members safe, not to tune matching.",
  },
];

export default async function FeedbackDesk({ searchParams }: PageProps<"/admin/feedback">) {
  await requireStaff(safetyRoles);
  const params = await searchParams;
  const view = viewParam(params.show);
  const before = beforeParam(params.before);
  const city = typeof params.city === "string" && /^[a-z]{2,8}$/.test(params.city) ? params.city : "";
  const supabase = await createClient();
  const [found, cities] = await Promise.all([
    supabase.rpc("admin_date_feedback", {
      show: view,
      ...(city ? { city_code: city } : {}),
      ...(before ? { before } : {}),
    }),
    supabase.from("cities").select("code, name").order("name"),
  ]);
  if (found.error) return <ErrorNotice>{errorText({}, rpcCode(found.error))}</ErrorNotice>;
  if (cities.error) throw new Error(`cities failed: ${cities.error.code}`);
  const page = found.data as unknown as FeedbackPage;
  const totals = page.totals;
  const href = (query: Record<string, string>) => ({
    pathname: "/admin/feedback",
    query: { show: view, ...(city ? { city } : {}), ...query },
  });
  const chosen = views.find((v) => v.view === view)!;

  return (
    <div className="space-y-6">
      <PageHead context={`Since ${formatDate(totals.since)} · test accounts left out`} title="Date feedback" />
      <Figures
        items={[
          { value: totals.answers, label: "answers" },
          { value: totals.meet_again_yes, label: "would meet again", note: `${totals.meet_again_not_sure} not sure · ${totals.meet_again_no} no` },
          { value: totals.felt_unsafe, label: "did not feel safe", urgent: totals.felt_unsafe > 0 },
          { value: totals.not_as_profile, label: "not as their profile" },
          { value: totals.research, label: "may be read for matching" },
        ]}
      />
      <nav className="flex flex-wrap gap-2" aria-label="View">
        {views.map((v) => (
          <Link
            key={v.view}
            href={{ pathname: "/admin/feedback", query: { show: v.view, ...(city ? { city } : {}) } }}
            aria-current={v.view === view ? "page" : undefined}
            className={`${button.quiet} aria-[current=page]:border-ink aria-[current=page]:bg-ink aria-[current=page]:text-paper`}
          >
            {v.label}
          </Link>
        ))}
        {cities.data.map((c) => (
          <Link
            key={c.code}
            href={{ pathname: "/admin/feedback", query: { show: view, ...(c.code === city ? {} : { city: c.code }) } }}
            aria-current={c.code === city ? "page" : undefined}
            className={`${button.quiet} aria-[current=page]:border-ink aria-[current=page]:font-semibold`}
          >
            {c.name}
          </Link>
        ))}
      </nav>
      <p className="max-w-prose text-sm text-ink2">{chosen.says}</p>
      {page.rows.length === 0 ? <Empty>Nothing here yet.</Empty> : null}
      <ul className={page.rows.length > 0 ? "border-t border-ink" : ""}>
        {page.rows.map((row) => (
          <li key={`${row.date_id}-${row.member_id}`} className="space-y-1 border-b border-hairline py-4 text-sm">
            <p>
              <Link href={`/admin/members/${row.member_id}`} className={textLink}>
                {row.member}
              </Link>{" "}
              about{" "}
              <Link href={`/admin/members/${row.other_id}`} className={textLink}>
                {row.other}
              </Link>
              <span className="text-ink2">
                {" · "}
                {cities.data.find((c) => c.code === row.city_code)?.name ?? row.city_code}
                {row.date_at ? ` · date ${formatDateTime(row.date_at)}` : ""}
                {` · written ${formatDateTime(row.created_at)}`}
              </span>
            </p>
            <p className="flex flex-wrap gap-x-3">
              {answerWords(row).map((answer) => (
                <span key={answer.text} className={answer.concern ? "text-danger" : ""}>
                  {answer.text}
                </span>
              ))}
            </p>
            {row.comment ? <p className="max-w-prose break-words">&ldquo;{row.comment}&rdquo;</p> : null}
            {row.parts && view === "matching" ? (
              <p className="text-xs text-ink2">Score parts for them: {formatParts(row.parts)}</p>
            ) : null}
          </li>
        ))}
      </ul>
      <nav className="flex gap-3" aria-label="Pages">
        {before ? (
          <Link href={href({})} className={button.quiet}>
            Newest
          </Link>
        ) : null}
        {page.more ? (
          <Link href={href({ before: page.rows.at(-1)!.created_at })} className={button.quiet}>
            Older
          </Link>
        ) : null}
      </nav>
    </div>
  );
}
