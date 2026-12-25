import type { Metadata } from "next";
import Link from "next/link";
import { AutoRefresh } from "@/components/auto-refresh";
import { Badge } from "@/components/badge";
import { button, textLink } from "@/components/button";
import { Empty, ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { cafeClaimWords, type CafeNoShow } from "@/lib/admin/cafe";
import {
  categoryWords,
  dueWords,
  inView,
  isOpen,
  priorityWords,
  queueView,
  queueViews,
  raisedWords,
  safetyError,
  safetyNotice,
  statusWords,
  telUrl,
  type SafetyItem,
  holderWords,
} from "@/lib/admin/safety";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { formatDateTime, waitingFor } from "@/lib/format";
import { safetyRoles } from "@/lib/roles";
import { getSafetyHolders, getSafetyQueue } from "@/lib/rpc/safety";
import { createClient } from "@/lib/supabase/server";

// The open count is in the title, so a tab in the background still shows it.
export async function generateMetadata(): Promise<Metadata> {
  const { items, error } = await getSafetyQueue();
  const open = error ? 0 : items.filter(isOpen).length;
  return { title: open > 0 ? `(${open}) Safety` : "Safety" };
}

const name = (person: { first_name: string | null } | null) => person?.first_name || "Unnamed";

function Item({
  item,
  viewer,
  holders,
}: {
  item: SafetyItem;
  viewer: string;
  holders: Record<string, string>;
}) {
  const incident = item.item === "checkin";
  const open = isOpen(item);
  const href = incident ? `/admin/safety/checkin/${item.id}` : `/admin/safety/${item.id}`;
  const headingId = `item-${item.id}`;
  // The member on a date is the one to phone; on a P0 report, whoever raised it.
  const call = (incident || item.priority === "p0") && item.reporter?.phone_e164;

  return (
    <article aria-labelledby={headingId} className="border-b border-hairline py-4">
      <div className="flex flex-wrap items-center gap-2">
        <Badge tone={item.priority === "p0" ? "urgent" : item.priority === "p1" ? "warn" : "quiet"}>
          {priorityWords(item.priority)}
        </Badge>
        {open && item.overdue ? <Badge tone="urgent">Past its time</Badge> : null}
        {!open ? <Badge>Answered late</Badge> : null}
        {open && item.assigned_to ? (
          <Badge tone="strong">
            {holderWords(item, viewer, holders)}
          </Badge>
        ) : null}
      </div>

      <div className="mt-2 flex flex-col gap-3 wide:flex-row wide:items-start wide:justify-between">
        <div className="min-w-0 space-y-1">
          <h2 id={headingId} className="font-serif text-[26px] leading-tight">
            {categoryWords(item.category)}:{" "}
            {!incident && !item.reported ? "an erased account" : name(incident ? item.reporter : item.reported)}
          </h2>
          <p className="text-xs text-ink2">
            Opened {waitingFor(item.opened_at)} ago
            {open ? (
              <>
                {" · "}
                <span className={item.overdue ? "font-medium text-danger" : ""}>
                  {dueWords(item.respond_by)}
                </span>
              </>
            ) : (
              ` · ${statusWords(item.status)}`
            )}
          </p>
          {incident ? null : (
            <p className="text-sm">
              {raisedWords(item)}
              {item.reported
                ? ` about ${name(item.reported)} (${item.reported.open_reports} open)`
                : ""}
            </p>
          )}
          {item.date ? (
            <p className="text-sm">
              {item.date.venue_name} · {formatDateTime(item.date.starts_at)}
              {incident && item.date.other ? ` · with ${name(item.date.other)}` : ""}
            </p>
          ) : null}
          {item.details ? <p className="line-clamp-2 max-w-prose text-sm text-ink2">{item.details}</p> : null}
        </div>

        <div className="flex shrink-0 flex-wrap gap-2">
          {call ? (
            <a href={telUrl(item.reporter!.phone_e164!)} className={button.primary}>
              Call {name(item.reporter)}
            </a>
          ) : null}
          <Link href={href} className={button.quiet} aria-describedby={headingId}>
            {incident ? "Open incident" : "Open report"}
          </Link>
        </div>
      </div>
    </article>
  );
}

/** What cafés have said, so that a no-show neither member claimed is seen too. */
async function CafeNoShows() {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_cafe_no_shows");
  if (error) return <ErrorNotice>{safetyError(rpcCode(error))}</ErrorNotice>;
  const dates = data as unknown as CafeNoShow[];
  if (dates.length === 0) return null;
  return (
    <section aria-labelledby="cafe-no-shows" className="space-y-2">
      <h2 id="cafe-no-shows" className="border-b border-ink pb-1 font-serif text-[28px] leading-tight">
        Cafés say someone didn&apos;t come
      </h2>
      <ul>
        {dates.map((date) => (
          <li key={date.date_id} className="space-y-1 border-b border-hairline py-3 text-sm">
            <p>
              {formatDateTime(date.starts_at)} · {date.venue}
            </p>
            <p className="break-words">
              {date.people.map((person, i) => (
                <span key={person.id}>
                  {i > 0 ? " · " : ""}
                  <Link href={`/admin/members/${person.id}`} className={textLink}>
                    {name(person)}
                  </Link>{" "}
                  {person.came === null ? "not said" : person.came ? "came" : "did not come"}
                </span>
              ))}
            </p>
            <p className="text-ink2">{cafeClaimWords(date)}</p>
          </li>
        ))}
      </ul>
    </section>
  );
}

export default async function SafetyPage({ searchParams }: PageProps<"/admin/safety">) {
  const viewer = await requireStaff(safetyRoles);
  const params = await searchParams;
  const view = queueView(params.show);
  const { items, error } = await getSafetyQueue();
  if (error) return <ErrorNotice>{safetyError(rpcCode(error))}</ErrorNotice>;

  const open = items.filter(isOpen);
  const late = open.filter((i) => i.overdue).length;
  const shown = inView(items, view);
  const holders = await getSafetyHolders();
  const notice = safetyNotice(params.done);

  return (
    <div className="space-y-5">
      <AutoRefresh seconds={30} />
      <PageHead
        context={`${open.length} open · ${late} past their time · checks again every 30 seconds`}
        title="Safety"
        actions={
          <>
            <Link href="/admin/safety/closed" className={button.quiet}>
              Closed incidents
            </Link>
            <Link href="/admin/safety/bans" className={button.quiet}>
              Bans and appeals
            </Link>
          </>
        }
      />
      {notice ? <Notice>{notice}</Notice> : null}
      <p className="max-w-prose text-sm">
        If someone is in danger, call 112 first. Never contact the other person before you have
        spoken to the member who needs help.
      </p>

      <nav aria-label="Show" className="flex flex-wrap gap-2">
        {queueViews.map((tab) => (
          <Link
            key={tab.key}
            href={tab.key === "all" ? "/admin/safety" : `/admin/safety?show=${tab.key}`}
            aria-current={tab.key === view ? "page" : undefined}
            className={tab.key === view ? button.primary : button.quiet}
          >
            {tab.label} ({inView(items, tab.key).filter(isOpen).length})
          </Link>
        ))}
      </nav>

      {shown.length === 0 ? (
        <Empty>Nothing is waiting.</Empty>
      ) : (
        <div className="border-t border-ink">
          {shown.map((item) => (
            <Item
              key={`${item.item}-${item.id}`}
              item={item}
              viewer={viewer.userId}
              holders={holders}
            />
          ))}
        </div>
      )}
      <CafeNoShows />
    </div>
  );
}
