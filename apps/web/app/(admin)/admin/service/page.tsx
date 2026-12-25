import type { Metadata } from "next";
import { Figures } from "@/components/figures";
import { Empty, ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import {
  errorWords,
  quickMissed,
  quickWords,
  stale,
  uptimeWords,
  type ServiceLevels,
} from "@/lib/admin/service";
import { requireStaff } from "@/lib/auth";
import { errorText, rpcCode } from "@/lib/errors";
import { formatDate, formatDateTime } from "@/lib/format";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = { title: "Service levels" };

const heading = "border-b border-ink pb-1 font-serif text-[28px] leading-tight";

export default async function ServicePage() {
  await requireStaff();
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_service_levels");
  if (error) return <ErrorNotice>{errorText({}, rpcCode(error))}</ErrorNotice>;
  const levels = data as unknown as ServiceLevels;
  const { hour, month, days } = levels;

  return (
    <div className="space-y-8">
      <PageHead
        context={
          hour.last_report
            ? `Last measured ${formatDateTime(hour.last_report)}`
            : "Not measured yet"
        }
        title="Service levels"
      />
      {stale(hour.last_report) ? (
        <Notice>
          Nothing has been reported for over 15 minutes. The server reports every five minutes; on
          a development machine nothing does.
        </Notice>
      ) : null}
      <Figures
        items={[
          {
            value: uptimeWords(month.uptime),
            label: "up, last 30 days",
            note: "target 99.5%",
            urgent: month.uptime !== null && month.uptime < 0.995,
          },
          {
            value: quickWords(month),
            label: "requests within 400 ms, 30 days",
            note: "target 95%",
            urgent: quickMissed(month),
          },
          {
            value: hour.p95_ms === null ? "–" : `${hour.p95_ms} ms`,
            label: "95th percentile, latest five minutes",
            note: "target under 400 ms",
            urgent: hour.p95_ms !== null && hour.p95_ms > 400,
          },
          { value: errorWords(hour), label: "server errors, last hour" },
          {
            value: hour.slow_queries,
            label: "database requests over 500 ms, last hour",
            urgent: hour.slow_queries > 0,
          },
        ]}
      />
      <p className="max-w-prose text-sm text-ink2">
        Measured on the server itself, from its proxy and database logs. An outage of the whole PC
        or its connection is seen only by the outside uptime monitor.
      </p>
      <section aria-labelledby="days" className="space-y-3">
        <h2 id="days" className={heading}>
          Day by day
        </h2>
        {days.length === 0 ? (
          <Empty>Nothing measured in the last 30 days.</Empty>
        ) : (
          <table className="table text-sm">
            <thead>
              <tr>
                <th scope="col">Day</th>
                <th scope="col">Within 400 ms</th>
                <th scope="col">Worst 95th percentile</th>
                <th scope="col">Server errors</th>
                <th scope="col">Slow database requests</th>
                <th scope="col">Minutes down</th>
              </tr>
            </thead>
            <tbody>
              {days.map((day) => (
                <tr key={day.day}>
                  <th scope="row" className="py-3 pr-3 text-left font-normal max-wide:block">
                    {formatDate(day.day)}
                  </th>
                  <td data-label="Within 400 ms" className={quickMissed(day) ? "text-danger" : ""}>
                    {quickWords(day)}
                  </td>
                  <td data-label="Worst 95th percentile">
                    {day.worst_p95_ms === null ? "–" : `${day.worst_p95_ms} ms`}
                  </td>
                  <td data-label="Server errors">{errorWords(day)}</td>
                  <td data-label="Slow database requests">{day.slow_queries}</td>
                  <td data-label="Minutes down">{day.failed_minutes}</td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </section>
    </div>
  );
}
