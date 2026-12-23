import type { Metadata } from "next";
import { ActionForm } from "@/components/action-form";
import { button, input } from "@/components/button";
import { ShareButtons } from "@/components/code-share";
import { Empty, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { SubmitButton } from "@/components/submit-button";
import { requirePartner } from "@/lib/auth";
import { formatDate } from "@/lib/format";
import { codeState } from "@/lib/partner/codes";
import { getCodes, getEvents } from "@/lib/partner/data";
import { isCancellable, partnerEventNotice } from "@/lib/partner/events";
import { createCode } from "./actions";

export const metadata: Metadata = { title: "Codes" };

const label = "mb-1 block text-xs font-medium text-ink2";

export default async function CodesPage({ searchParams }: PageProps<"/partner/codes">) {
  await requirePartner();
  const { done } = await searchParams;
  const [codes, events] = await Promise.all([getCodes(), getEvents()]);
  const notice = partnerEventNotice(done);
  const eventName = (id: string) => events.find((e) => e.event_id === id)?.title ?? "An event";
  const open = events.filter((e) => isCancellable(e));

  return (
    <div className="space-y-8">
      <PageHead context="How people join through you" title="Codes" />
      {notice ? <Notice>{notice}</Notice> : null}
      <p className="max-w-prose text-sm">
        Someone who joins with your code, in your city, counts as a member you brought. A code for an
        event takes them to that event.
      </p>

      {codes.length === 0 ? (
        <Empty>No codes yet. Make one below.</Empty>
      ) : (
        <table className="table text-sm">
          <thead>
            <tr>
              <th scope="col">Code</th>
              <th scope="col">For</th>
              <th scope="col">Used</th>
              <th scope="col">State</th>
              <th scope="col">Share</th>
            </tr>
          </thead>
          <tbody>
            {codes.map((code) => (
              <tr key={code.code}>
                <td data-label="Code" className="font-medium break-all">
                  {code.code}
                </td>
                <td data-label="For" className="break-words">
                  {code.event_id ? eventName(code.event_id) : "Your link"}
                </td>
                <td data-label="Used" className="tabular-nums">
                  {code.uses}
                  {code.max_uses === null ? "" : ` of ${code.max_uses}`}
                </td>
                <td data-label="State">{codeState(code)}</td>
                <td data-label="Share">
                  {code.url && code.is_active ? (
                    <div className="space-y-1 text-right wide:text-left">
                      <p className="text-xs break-all text-ink2">{code.url}</p>
                      <ShareButtons code={code} />
                    </div>
                  ) : (
                    <span className="text-ink2">No link</span>
                  )}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      )}

      <section aria-labelledby="make" className="space-y-3">
        <h2 id="make" className="border-b border-ink pb-1 font-serif text-[28px] leading-tight">
          Make a code
        </h2>
        <ActionForm key={codes.length} action={createCode} className="max-w-xl">
          <div>
            <label htmlFor="code" className={label}>
              Your own word (optional)
            </label>
            <input
              id="code"
              name="code"
              autoCapitalize="characters"
              autoComplete="off"
              maxLength={24}
              placeholder="RUNCLUB"
              aria-describedby="code-help"
              className={input}
            />
            <p id="code-help" className="mt-1 text-xs text-ink2">
              4 to 20 letters and numbers. Leave it empty and we make one up.
            </p>
          </div>
          <div>
            <label htmlFor="event_id" className={label}>
              For
            </label>
            <select id="event_id" name="event_id" defaultValue="" className={input}>
              <option value="">Joining Mila through you</option>
              {open.map((event) => (
                <option key={event.event_id} value={event.event_id}>
                  {event.title} ({formatDate(event.starts_at)})
                </option>
              ))}
            </select>
          </div>
          <div>
            <label htmlFor="max_uses" className={label}>
              Most people who can use it (optional)
            </label>
            <input
              id="max_uses"
              name="max_uses"
              type="number"
              min={1}
              max={100000}
              className={`${input} max-w-40`}
            />
          </div>
          <SubmitButton className={button.primary}>Make code</SubmitButton>
        </ActionForm>
      </section>
    </div>
  );
}
