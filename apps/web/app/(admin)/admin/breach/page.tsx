import type { Metadata } from "next";
import { AutoRefresh } from "@/components/auto-refresh";
import { BreachForm } from "@/components/breach-form";
import { button } from "@/components/button";
import { ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { SubmitButton } from "@/components/submit-button";
import {
  breachError,
  breachNotice as noticeWords,
  deliveryLines,
  hasFailures,
  type BreachNotice,
} from "@/lib/admin/breach";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { formatDateTime } from "@/lib/format";
import { ownerOnly } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";
import { breachNotice, retryNotice } from "./actions";

export const metadata: Metadata = { title: "Breach notice" };

const heading = "border-b border-ink pb-1 font-serif text-[28px] leading-tight";

export default async function BreachPage({ searchParams }: PageProps<"/admin/breach">) {
  await requireStaff(ownerOnly);
  const { done, error: code } = await searchParams;
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_breach_notices");
  if (error) return <ErrorNotice>{breachError(rpcCode(error))}</ErrorNotice>;
  const sent = data as unknown as BreachNotice[];
  const notice = noticeWords(done);
  const problem = breachError(code);

  return (
    <div className="space-y-8">
      <PageHead context="When members' data has been seen, taken or lost" title="Breach notice" />
      {notice ? <Notice>{notice}</Notice> : null}
      {problem ? <ErrorNotice>{problem}</ErrorNotice> : null}
      <p className="max-w-prose text-sm">
        Tells the affected members at once: a message in the app with a notification, a text, and an
        email where they gave an address. It goes whatever the hour. Follow the breach runbook
        (docs/runbooks/breach.md) first: the Computer Emergency Response Team (CERT-In) and the Data
        Protection Board have to be told too, each by its own deadline.
      </p>

      <BreachForm action={breachNotice} />

      <section aria-labelledby="sent" className="space-y-3">
        <h2 id="sent" className={heading}>
          Sent
        </h2>
        {sent.length === 0 ? (
          <p className="text-sm text-ink2">No breach notice has been sent.</p>
        ) : (
          <>
            <AutoRefresh seconds={30} />
            <ul>
              {sent.map((item) => (
                <li key={item.id} className="space-y-1 border-b border-hairline py-3 text-sm">
                  <p className="font-medium">{item.subject}</p>
                  <p className="text-xs text-ink2">
                    {formatDateTime(item.at)} · {item.by ?? "a former owner"} ·{" "}
                    {item.everyone ? "every member" : "a list"}
                  </p>
                  <p className="max-w-prose break-words whitespace-pre-wrap">{item.message}</p>
                  {deliveryLines(item).map((line) => (
                    <p key={line} className="text-ink2">
                      {line}
                    </p>
                  ))}
                  {hasFailures(item) ? (
                    <form action={retryNotice}>
                      <input type="hidden" name="notice_id" value={item.id} />
                      <SubmitButton className={button.quiet}>Send the failed ones again</SubmitButton>
                    </form>
                  ) : null}
                </li>
              ))}
            </ul>
          </>
        )}
      </section>
    </div>
  );
}
