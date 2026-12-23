import type { Metadata } from "next";
import Link from "next/link";
import { button, textLink } from "@/components/button";
import { Figures } from "@/components/figures";
import { ErrorNotice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { SubmitButton } from "@/components/submit-button";
import {
  EDIT_QUEUE_LIMIT,
  PROFILE_QUEUE_LIMIT,
  type ModerationItem,
  type ReviewProfile,
} from "@/lib/admin/review";
import type { RunSummary } from "@/lib/admin/matches";
import type { WaitingEvent } from "@/lib/rpc/partners";
import { paymentsPath } from "@/lib/admin/payments";
import { OVERDUE_HOURS } from "@/lib/admin/verification";
import { requireStaff } from "@/lib/auth";
import { errorText, rpcCode } from "@/lib/errors";
import { formatDate, formatDateTime, waitingFor, words } from "@/lib/format";
import {
  hasRole,
  moneyRoles,
  ownerOnly,
  reviewerRoles,
  safetyRoles,
  supportRoles,
} from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";
import { acknowledgeAlert } from "./actions";

export const metadata: Metadata = { title: "Overview" };

type Client = Awaited<ReturnType<typeof createClient>>;

const fail = (what: string, code: string | undefined): never => {
  throw new Error(`${what} failed: ${code}`);
};

const capped = (count: number, limit: number) => (count >= limit ? `${limit}+` : String(count));

/** What a reviewer has waiting. */
async function reviewerView(supabase: Client) {
  const [profiles, edits, pairs, runs, events] = await Promise.all([
    supabase.rpc("admin_review_queue"),
    supabase.rpc("admin_moderation_queue"),
    supabase.from("introductions").select("id", { count: "exact", head: true }).eq("status", "proposed"),
    supabase.rpc("admin_runs"),
    supabase.rpc("admin_events_queue"),
  ]);
  if (profiles.error) fail("admin_review_queue", profiles.error.code);
  if (edits.error) fail("admin_moderation_queue", edits.error.code);
  if (pairs.error) fail("introductions", pairs.error.code);
  if (runs.error) fail("admin_runs", runs.error.code);
  if (events.error) fail("admin_events_queue", events.error.code);

  const profileQueue = profiles.data as unknown as ReviewProfile[];
  const editQueue = edits.data as unknown as ModerationItem[];
  // Newest first, so the first of each city is its latest.
  const latest = (runs.data as unknown as RunSummary[]).filter(
    (run, i, all) => all.findIndex((r) => r.city_code === run.city_code) === i,
  );
  // The longest waiting first.
  const eventQueue = events.data as unknown as WaitingEvent[];
  return { profileQueue, editQueue, pairs: pairs.count ?? 0, latest, eventQueue };
}

type Queue = { queue: string; count: number; overdue: number; oldest_at: string | null };

/**
 * What the person on call has waiting: reports, people to ring and messages to
 * answer. The server leaves out the queues a role can't open.
 */
async function onCallQueues(supabase: Client) {
  const home = await supabase.rpc("admin_home");
  if (home.error) fail("admin_home", home.error.code);
  const { queues } = home.data as unknown as { queues: Queue[] };
  return {
    safety: queues.find((q) => q.queue === "safety"),
    verification: queues.find((q) => q.queue === "verification"),
    // Open support messages, and copies of data that have not been made.
    support: queues.find((q) => q.queue === "data_requests"),
  };
}

/** The page an alert is about, for those who may open it. */
function alertLink(
  alert: { kind: string; context: unknown },
  roles: Parameters<typeof hasRole>[0],
): { href: string; label: string } | null {
  const context = (alert.context ?? {}) as {
    report_id?: unknown;
    checkin_id?: unknown;
    partner_id?: unknown;
    payment_id?: unknown;
  };
  if (alert.kind === "support_safety" && hasRole(roles, supportRoles)) {
    return { href: "/admin/support?show=safety", label: "Open support" };
  }
  if (["export_failed", "erasure_late"].includes(alert.kind) && hasRole(roles, supportRoles)) {
    return { href: "/admin/data-requests", label: "Open data requests" };
  }
  if (alert.kind === "erasure_held" && hasRole(roles, safetyRoles)) {
    return { href: "/admin/safety", label: "Open safety" };
  }
  if (alert.kind === "captured_not_booked" && hasRole(roles, moneyRoles)) {
    return { href: paymentsPath("all"), label: "Open payments" };
  }
  if (alert.kind === "review_late" && hasRole(roles, reviewerRoles)) {
    return { href: "/admin/review", label: "Review profiles" };
  }
  if (hasRole(roles, safetyRoles)) {
    if (typeof context.checkin_id === "string") {
      return { href: `/admin/safety/checkin/${context.checkin_id}`, label: "Open incident" };
    }
    if (typeof context.report_id === "string") {
      return { href: `/admin/safety/${context.report_id}`, label: "Open report" };
    }
  }
  if (typeof context.partner_id === "string" && hasRole(roles, ownerOnly)) {
    return { href: `/admin/partners/${context.partner_id}`, label: "Open partner" };
  }
  if (typeof context.payment_id === "string" && hasRole(roles, moneyRoles)) {
    // A refund still being retried is not yet in the list of problems.
    const view = alert.kind === "refund_retrying" || alert.kind === "refund_mismatch" ? "all" : "problem";
    return { href: paymentsPath(view), label: "Open payments" };
  }
  return alert.kind.startsWith("slots_") && hasRole(roles, ownerOnly)
    ? { href: "/admin/venues", label: "Add times" }
    : null;
}

export default async function AdminHome({ searchParams }: PageProps<"/admin">) {
  // Layouts don't re-run on every navigation, so each page checks for itself.
  const viewer = await requireStaff();
  const params = await searchParams;
  const supabase = await createClient();

  const alerts = await supabase
    .from("ops_alerts")
    .select("id, kind, severity, text, context, created_at, acked_at")
    .is("resolved_at", null)
    .order("severity")
    .order("created_at", { ascending: false })
    .limit(20);
  if (alerts.error) throw new Error(`ops_alerts failed: ${rpcCode(alerts.error)}`);

  const view = hasRole(viewer.roles, reviewerRoles) ? await reviewerView(supabase) : null;
  const onCall =
    hasRole(viewer.roles, safetyRoles) || hasRole(viewer.roles, supportRoles)
      ? await onCallQueues(supabase)
      : null;
  const safety = onCall?.safety;
  const verification = onCall?.verification;
  const support = onCall?.support;
  const problem = errorText({}, params.error);
  const oldest = (since: string | undefined) =>
    since ? `oldest waiting ${waitingFor(since)}` : "nothing waiting";

  return (
    <div className="space-y-8">
      <PageHead context={formatDate(new Date().toISOString())} title="Overview" />
      {params.denied ? <ErrorNotice>Your role can&apos;t open that page.</ErrorNotice> : null}
      {problem ? <ErrorNotice>{problem}</ErrorNotice> : null}

      {safety ? (
        <section aria-labelledby="safety" className="space-y-3">
          <h2 id="safety" className="font-serif text-[28px]">
            Safety
          </h2>
          <Figures
            items={[
              {
                value: safety.count,
                label: "reports and incidents",
                note: oldest(safety.oldest_at ?? undefined),
                urgent: safety.count > 0,
              },
              { value: safety.overdue, label: "past their time", urgent: safety.overdue > 0 },
            ]}
          />
          <p className="text-sm">
            <Link href="/admin/safety" className={textLink}>
              Open the safety queue
            </Link>
          </p>
        </section>
      ) : null}

      {verification ? (
        <section aria-labelledby="verification" className="space-y-3">
          <h2 id="verification" className="font-serif text-[28px]">
            Identity checks
          </h2>
          <Figures
            items={[
              {
                value: verification.count,
                label: "waiting for a call",
                note: oldest(verification.oldest_at ?? undefined),
                urgent: verification.count > 0,
              },
              {
                value: verification.overdue,
                label: `waiting over ${OVERDUE_HOURS} hours`,
                urgent: verification.overdue > 0,
              },
            ]}
          />
          <p className="text-sm">
            <Link href="/admin/verification" className={textLink}>
              Open the call list
            </Link>
          </p>
        </section>
      ) : null}

      {support ? (
        <section aria-labelledby="support" className="space-y-3">
          <h2 id="support" className="font-serif text-[28px]">
            Support
          </h2>
          <Figures
            items={[
              {
                value: support.count,
                label: "messages and stuck copies",
                note: oldest(support.oldest_at ?? undefined),
                urgent: support.count > 0,
              },
              { value: support.overdue, label: "past their time", urgent: support.overdue > 0 },
            ]}
          />
          <p className="flex flex-wrap gap-x-5 gap-y-2 text-sm">
            <Link href="/admin/support" className={textLink}>
              Answer messages
            </Link>
            <Link href="/admin/data-requests" className={textLink}>
              Data requests
            </Link>
          </p>
        </section>
      ) : null}

      {view ? (
        <>
          <Figures
            items={[
              {
                value: capped(view.profileQueue.length, PROFILE_QUEUE_LIMIT),
                label: "profiles to review",
                note: oldest(view.profileQueue[0]?.submitted_at),
              },
              {
                value: capped(view.editQueue.length, EDIT_QUEUE_LIMIT),
                label: "edits and flags",
                note: oldest(view.editQueue[0]?.created_at),
              },
              { value: view.pairs, label: "pairs to review", urgent: view.pairs > 0 },
              {
                value: view.eventQueue.length,
                label: "events to approve",
                note: oldest(view.eventQueue[0]?.submitted_at),
              },
              { value: alerts.data.length, label: "open alerts" },
            ]}
          />
          <p className="flex flex-wrap gap-x-5 gap-y-2 text-sm">
            <Link href="/admin/review" className={textLink}>
              Review profiles
            </Link>
            <Link href="/admin/edits" className={textLink}>
              Check edits and flags
            </Link>
            <Link href="/admin/matches" className={textLink}>
              Review matches
            </Link>
            <Link href="/admin/events" className={textLink}>
              Approve events
            </Link>
          </p>

          <section aria-labelledby="runs">
            <h2 id="runs" className="mb-2 font-serif text-[28px]">
              Latest matching runs
            </h2>
            {view.latest.length === 0 ? (
              <p className="text-sm text-ink2">Nothing has run yet.</p>
            ) : (
              <table className="table text-sm">
                <thead>
                  <tr>
                    <th scope="col">City</th>
                    <th scope="col">Week of</th>
                    <th scope="col">State</th>
                    <th scope="col">Proposed</th>
                    <th scope="col">Approved</th>
                    <th scope="col">Held</th>
                  </tr>
                </thead>
                <tbody>
                  {view.latest.map((run) => (
                    <tr key={run.id}>
                      <td data-label="City">
                        <Link href={`/admin/matches?city=${run.city_code}`} className={textLink}>
                          {run.city_code.toUpperCase()}
                        </Link>
                      </td>
                      <td data-label="Week of">{formatDate(run.week_start ?? run.started_at)}</td>
                      <td data-label="State" className={run.status === "failed" ? "text-danger" : ""}>
                        {words(run.status)}
                      </td>
                      <td data-label="Proposed">{run.pairs_proposed ?? 0}</td>
                      <td data-label="Approved">{run.approved}</td>
                      <td data-label="Held">{run.held}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            )}
          </section>
        </>
      ) : null}

      <section aria-labelledby="alerts">
        <h2 id="alerts" className="mb-2 font-serif text-[28px]">
          Alerts
        </h2>
        {alerts.data.length === 0 ? (
          <p className="text-sm text-ink2">No open alerts.</p>
        ) : (
          <ul className="border-t border-ink">
            {alerts.data.map((alert) => {
              const link = alertLink(alert, viewer.roles);
              return (
                <li
                  key={alert.id}
                  className="flex flex-wrap items-center justify-between gap-3 border-b border-hairline py-3"
                >
                  <div className="min-w-0">
                    <p className={alert.severity === "p0" ? "font-medium text-danger" : ""}>
                      {alert.severity === "p0" ? "Urgent: " : ""}
                      {alert.text}
                    </p>
                    <p className="text-xs text-ink2">
                      {formatDateTime(alert.created_at)}
                      {alert.acked_at ? ` · acknowledged ${formatDateTime(alert.acked_at)}` : ""}
                    </p>
                  </div>
                  {link ? (
                    <Link href={link.href} className={`${textLink} text-sm`}>
                      {link.label}
                    </Link>
                  ) : null}
                  {alert.acked_at ? null : (
                    <form action={acknowledgeAlert}>
                      <input type="hidden" name="alert_id" value={alert.id} />
                      <SubmitButton className={button.quiet}>Acknowledge</SubmitButton>
                    </form>
                  )}
                </li>
              );
            })}
          </ul>
        )}
      </section>
    </div>
  );
}
