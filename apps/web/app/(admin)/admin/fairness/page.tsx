import type { Metadata } from "next";
import { Badge } from "@/components/badge";
import { Figures } from "@/components/figures";
import { Empty, ErrorNotice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import {
  groupings,
  groupName,
  groupsBy,
  overWords,
  percent,
  tooYoung,
  type FairCity,
} from "@/lib/admin/fairness";
import { requireStaff } from "@/lib/auth";
import { errorText, rpcCode } from "@/lib/errors";
import { formatDate } from "@/lib/format";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = { title: "Fairness" };

const heading = "border-b border-ink pb-1 font-serif text-[28px] leading-tight";

function City({ city }: { city: FairCity }) {
  const now = city.now;
  return (
    <section aria-labelledby={`city-${city.city_code}`} className="space-y-5">
      <h2 id={`city-${city.city_code}`} className={heading}>
        {city.name}
      </h2>
      {!city.weekly_matching_open ? (
        <p className="text-sm text-ink2">Weekly introductions are off here.</p>
      ) : !now || now.eligible === 0 ? (
        <p className="text-sm text-ink2">
          Nobody has been in the pool for 4 weeks yet, so there is nothing to compare.
        </p>
      ) : (
        <>
          {tooYoung(city.weekly_matching_since) ? (
            <p className="text-sm text-ink2">
              Weekly introductions started less than 4 weeks ago; the monthly check waits until then.
            </p>
          ) : null}
          <Figures
            items={[
              { value: now.eligible, label: "members in the pool for 4 weeks or more" },
              { value: now.missed, label: "had no introduction in the last 4 weeks" },
              { value: percent(now.share), label: "of them" },
            ]}
          />
          {groupings.map((grouping) => (
            <div key={grouping.by} className="space-y-2">
              <h3 className="font-serif text-[24px] leading-tight">{grouping.title}</h3>
              <table className="table text-sm">
                <thead>
                  <tr>
                    <th scope="col">{grouping.column}</th>
                    <th scope="col">Members</th>
                    <th scope="col">No introduction</th>
                    <th scope="col">Share</th>
                    <th scope="col">Against the average</th>
                  </tr>
                </thead>
                <tbody>
                  {groupsBy(now, grouping.by).map((g) => (
                    <tr key={g.group}>
                      <td data-label={grouping.column}>{groupName(g.by, g.group)}</td>
                      <td data-label="Members">{g.eligible}</td>
                      <td data-label="No introduction">{g.missed}</td>
                      <td data-label="Share">{percent(g.share)}</td>
                      <td data-label="Against the average">
                        {g.over ? (
                          <Badge tone="urgent">Over 1.5 times</Badge>
                        ) : g.eligible < 5 ? (
                          <span className="text-ink2">Too few to say</span>
                        ) : (
                          <span className="text-ink2">Within</span>
                        )}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          ))}
        </>
      )}
      {city.checks.length > 0 ? (
        <div className="space-y-2">
          <h3 className="font-serif text-[24px] leading-tight">Monthly checks</h3>
          <ul className="border-t border-ink">
            {city.checks.map((check) => (
              <li key={check.month} className="border-b border-hairline py-3 text-sm">
                <p>
                  {formatDate(check.checked_at)}: {check.missed} of {check.eligible} (
                  {percent(check.share)}) had no introduction.
                </p>
                <p className={check.over.length > 0 ? "text-danger" : "text-ink2"}>
                  {overWords(check.over)}
                </p>
              </li>
            ))}
          </ul>
        </div>
      ) : null}
    </section>
  );
}

export default async function FairnessPage() {
  await requireStaff();
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_fairness");
  if (error) return <ErrorNotice>{errorText({}, rpcCode(error))}</ErrorNotice>;
  const cities = data as unknown as FairCity[];
  return (
    <div className="space-y-8">
      <PageHead context="Who is being left out · test accounts left out" title="Fairness" />
      <p className="max-w-prose text-sm text-ink2">
        Members who have been in the weekly pool for at least 4 weeks and had no introduction in the
        last 4. A group of 5 or more whose share is over 1.5 times the city&apos;s is flagged, and
        once a month an alert says so.
      </p>
      {cities.length === 0 ? <Empty>No city is open.</Empty> : null}
      {cities.map((city) => (
        <City key={city.city_code} city={city} />
      ))}
    </div>
  );
}
