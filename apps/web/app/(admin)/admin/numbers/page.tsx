import type { Metadata } from "next";
import Link from "next/link";
import { button, input, textLink } from "@/components/button";
import { Figures } from "@/components/figures";
import { ErrorNotice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { labelText } from "@/components/staff-forms";
import { alertLink } from "@/lib/admin/alerts";
import {
  dateParam,
  funnelColumns,
  shareWords,
  shownTile,
  type Metrics,
  type Week,
} from "@/lib/admin/numbers";
import { requireStaff } from "@/lib/auth";
import { errorText, rpcCode } from "@/lib/errors";
import { formatDate, formatDateTime } from "@/lib/format";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = { title: "Numbers" };

const heading = "border-b border-ink pb-1 font-serif text-[28px] leading-tight";

/** The count with a line under it, as long as its share of the week's introductions. */
function Cell({ value, of }: { value: number; of: number }) {
  return (
    <span className="inline-block min-w-12 text-right wide:text-left">
      <span className="tabular-nums">{value}</span>
      <svg
        viewBox="0 0 100 4"
        preserveAspectRatio="none"
        aria-hidden="true"
        className="mt-1 block h-1 w-16"
      >
        <rect width="100" height="4" className="fill-hairline" />
        <rect width={of > 0 ? (value / of) * 100 : 0} height="4" className="fill-ink" />
      </svg>
    </span>
  );
}

function Funnel({ weeks }: { weeks: Week[] }) {
  return (
    <table className="table text-sm">
      <thead>
        <tr>
          <th scope="col">Week of</th>
          {funnelColumns.map((column) => (
            <th key={column.key} scope="col">
              {column.label}
            </th>
          ))}
        </tr>
      </thead>
      <tbody>
        {[...weeks].reverse().map((week) => (
          <tr key={week.week}>
            <th scope="row" className="py-3 pr-3 text-left font-normal max-wide:block">
              {formatDate(week.week)}
            </th>
            {funnelColumns.map((column) => (
              <td key={column.key} data-label={column.label}>
                <Cell value={week[column.key]} of={week.sent} />
              </td>
            ))}
          </tr>
        ))}
      </tbody>
    </table>
  );
}

export default async function NumbersPage({ searchParams }: PageProps<"/admin/numbers">) {
  const viewer = await requireStaff();
  const params = await searchParams;
  const city = typeof params.city === "string" && /^[a-z]{2,8}$/.test(params.city) ? params.city : "";
  const from = dateParam(params.from);
  const to = dateParam(params.to);
  const supabase = await createClient();
  const [metrics, cities, alerts] = await Promise.all([
    supabase.rpc("admin_metrics", {
      ...(city ? { city_code: city } : {}),
      ...(from ? { from_date: from } : {}),
      ...(to ? { to_date: to } : {}),
    }),
    supabase.from("cities").select("code, name").order("name"),
    supabase
      .from("ops_alerts")
      .select("id, kind, severity, text, context, created_at")
      .is("resolved_at", null)
      .order("severity")
      .order("created_at", { ascending: false })
      .limit(50),
  ]);
  if (cities.error) throw new Error(`cities failed: ${cities.error.code}`);
  if (alerts.error) throw new Error(`ops_alerts failed: ${alerts.error.code}`);

  const problem = metrics.error
    ? errorText({ invalid_value: "Choose a period of up to 400 days that starts before it ends." },
        rpcCode(metrics.error))
    : null;
  const data = metrics.error ? null : (metrics.data as unknown as Metrics);
  const cityName = (code: string) => cities.data.find((c) => c.code === code)?.name ?? code;

  return (
    <div className="space-y-8">
      <PageHead
        context={
          data
            ? `${data.city_code ? cityName(data.city_code) : "All cities"} · ${formatDate(data.from_date)} to ${formatDate(data.to_date)} · test accounts left out`
            : "Launch numbers"
        }
        title="Numbers"
      />

      <form method="get" className="flex flex-wrap items-end gap-3">
        <div>
          <label htmlFor="city" className={labelText}>
            City
          </label>
          <select id="city" name="city" defaultValue={city} className={input}>
            <option value="">All cities</option>
            {cities.data.map((c) => (
              <option key={c.code} value={c.code}>
                {c.name}
              </option>
            ))}
          </select>
        </div>
        <div>
          <label htmlFor="from" className={labelText}>
            From
          </label>
          <input id="from" type="date" name="from" defaultValue={data?.from_date ?? from ?? ""} className={input} />
        </div>
        <div>
          <label htmlFor="to" className={labelText}>
            To
          </label>
          <input id="to" type="date" name="to" defaultValue={data?.to_date ?? to ?? ""} className={input} />
        </div>
        <button type="submit" className={button.quiet}>
          Show
        </button>
      </form>

      {problem ? <ErrorNotice>{problem}</ErrorNotice> : null}

      {data ? (
        <>
          <Figures
            items={data.tiles.map((tile) => {
              const shown = shownTile(tile);
              return {
                value: shown.value,
                label: shown.label,
                note: shown.note,
                urgent: shown.missed,
              };
            })}
          />

          <section aria-labelledby="funnel" className="space-y-3">
            <h2 id="funnel" className={heading}>
              Week by week
            </h2>
            <p className="max-w-prose text-sm text-ink2">
              Each week&apos;s introductions, followed to where they got. The lines compare with what
              was sent that week.
            </p>
            {data.weeks.every((w) => w.sent === 0) ? (
              <p className="text-sm text-ink2">No introductions were sent in this period.</p>
            ) : (
              <Funnel weeks={data.weeks} />
            )}
          </section>

          <section aria-labelledby="partners" className="space-y-3">
            <h2 id="partners" className={heading}>
              Partners
            </h2>
            {data.partners.length === 0 ? (
              <p className="text-sm text-ink2">No partners here yet.</p>
            ) : (
              <table className="table text-sm">
                <thead>
                  <tr>
                    <th scope="col">Partner</th>
                    <th scope="col">City</th>
                    <th scope="col">Events</th>
                    <th scope="col">Brought</th>
                    <th scope="col">Verified</th>
                    <th scope="col">Passes</th>
                    <th scope="col">Share</th>
                  </tr>
                </thead>
                <tbody>
                  {data.partners.map((p) => (
                    <tr key={p.partner_id}>
                      <td data-label="Partner">{p.name}</td>
                      <td data-label="City">{cityName(p.city_code)}</td>
                      <td data-label="Events">{p.events}</td>
                      <td data-label="Brought">{p.members_brought}</td>
                      <td data-label="Verified">{p.verified}</td>
                      <td data-label="Passes">{p.passes}</td>
                      <td data-label="Share">{shareWords(p.share_paise)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            )}
          </section>
        </>
      ) : null}

      <section aria-labelledby="health" className="space-y-3">
        <h2 id="health" className={heading}>
          Health
        </h2>
        <p className="max-w-prose text-sm text-ink2">
          The server checks its schedules, messages, payments, text messages, disk and backups, and
          raises an alert when something is wrong.
        </p>
        {alerts.data.length === 0 ? (
          <p className="text-sm">No open alerts.</p>
        ) : (
          <ul className="border-t border-ink">
            {alerts.data.map((alert) => {
              const link = alertLink(alert, viewer.roles);
              return (
                <li key={alert.id} className="border-b border-hairline py-3 text-sm">
                  <p className={alert.severity === "p0" ? "font-medium text-danger" : ""}>
                    {alert.severity === "p0" ? "Urgent: " : ""}
                    {alert.text}
                  </p>
                  <p className="text-xs text-ink2">
                    Since {formatDateTime(alert.created_at)}
                    {link ? (
                      <>
                        {" · "}
                        <Link href={link.href} className={textLink}>
                          {link.label}
                        </Link>
                      </>
                    ) : null}
                  </p>
                </li>
              );
            })}
          </ul>
        )}
      </section>
    </div>
  );
}
