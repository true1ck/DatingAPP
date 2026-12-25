import type { Metadata } from "next";
import Link from "next/link";
import { ActionForm } from "@/components/action-form";
import { button, textLink } from "@/components/button";
import { Figures } from "@/components/figures";
import { Empty, ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { SubmitButton } from "@/components/submit-button";
import { telUrl } from "@/lib/admin/safety";
import {
  admittedWords,
  balanceWords,
  genderWords,
  sourceWords,
  waitlistError,
  type Waitlist,
} from "@/lib/admin/waitlist";
import { requireStaff } from "@/lib/auth";
import { isUuid } from "@/lib/codes";
import { rpcCode } from "@/lib/errors";
import { formatDate, waitingFor } from "@/lib/format";
import { hasRole, ownerOnly, privacyRoles } from "@/lib/roles";
import { createClient } from "@/lib/supabase/server";
import { admitOne } from "./actions";

export const metadata: Metadata = { title: "Waiting list" };

/** Says how the person just let in hears of it, or that staff have to tell them. */
function Admitted({ told, member }: { told: unknown; member: unknown }) {
  const { unheard, words } = admittedWords(told);
  if (!unheard) return <Notice>{words}</Notice>;
  return (
    <ErrorNotice>
      {words}
      {typeof member === "string" && isUuid(member) ? (
        <>
          {" "}
          <Link href={`/admin/members/${member}`} className={textLink}>
            Open their page
          </Link>
        </>
      ) : null}
    </ErrorNotice>
  );
}

export default async function WaitlistPage({ searchParams }: PageProps<"/admin/waitlist">) {
  const viewer = await requireStaff(privacyRoles);
  const params = await searchParams;
  const supabase = await createClient();
  const cities = await supabase.from("cities").select("code, name").order("code");
  if (cities.error) throw new Error(`could not list cities: ${cities.error.code}`);
  const code =
    cities.data.find((c) => c.code === params.city)?.code ??
    cities.data.find((c) => c.code === "blr")?.code ??
    cities.data[0]?.code;
  if (!code) return <Empty>No city has been added yet.</Empty>;

  const { data, error } = await supabase.rpc("admin_waitlist", { city_code: code });
  if (error) return <ErrorNotice>{waitlistError(rpcCode(error))}</ErrorNotice>;
  const list = data as unknown as Waitlist;
  const owner = hasRole(viewer.roles, ownerOnly);

  return (
    <div className="space-y-6">
      <PageHead context={`${list.city.name} · looking at this is recorded`} title="Waiting list" />
      {params.done === "admitted" ? <Admitted told={params.told} member={params.member} /> : null}

      {cities.data.length > 1 ? (
        <nav className="flex flex-wrap gap-2" aria-label="City">
          {cities.data.map((c) => (
            <Link
              key={c.code}
              href={{ pathname: "/admin/waitlist", query: { city: c.code } }}
              aria-current={c.code === code ? "page" : undefined}
              className={`${button.quiet} aria-[current=page]:border-ink aria-[current=page]:bg-ink aria-[current=page]:text-paper`}
            >
              {c.name}
            </Link>
          ))}
        </nav>
      ) : null}

      <p className="max-w-prose text-sm">{balanceWords(list.city)}</p>
      {list.counts.length > 0 ? (
        <Figures
          items={list.counts.map((count) => ({
            value: count.waiting,
            label: `${genderWords(count.gender)} waiting`,
            note: [
              `${count.admitted} let in`,
              count.oldest_at ? `longest ${waitingFor(count.oldest_at)}` : null,
            ]
              .filter(Boolean)
              .join(" · "),
          }))}
        />
      ) : null}

      {list.sources.length > 0 ? (
        <section aria-labelledby="sources" className="max-w-prose text-sm">
          <h2 id="sources" className="font-medium">
            Where people came from
          </h2>
          <ul className="mt-1">
            {list.sources.map((row) => (
              <li key={row.source}>
                {sourceWords(row.source, row.partner) ?? "Nowhere in particular"}: {row.joined}{" "}
                joined, {row.admitted} let in
              </li>
            ))}
          </ul>
        </section>
      ) : null}

      {list.waiting.length === 0 ? (
        <Empty>Nobody is waiting.</Empty>
      ) : (
        <ul aria-label="Waiting" className="border-t border-ink">
          {list.waiting.map((person) => (
            <li key={person.waitlist_id} className="border-b border-hairline py-2 text-sm [&_details]:border-b-0">
              <p>
                <a href={telUrl(person.phone_e164)} className={textLink}>
                  {person.phone_e164}
                </a>{" "}
                · {person.gender} · joined {formatDate(person.joined_at)}
                {sourceWords(person.source, person.partner)
                  ? ` · from ${sourceWords(person.source, person.partner)}`
                  : ""}
                {person.user_id ? (
                  <>
                    {" · "}
                    <Link href={`/admin/members/${person.user_id}`} className={textLink}>
                      {person.first_name || "Their account"}
                    </Link>
                  </>
                ) : null}
              </p>
              {owner ? (
                <div className="max-w-xl">
                  <ActionForm action={admitOne} summary="Let them in" className="space-y-3">
                    <input type="hidden" name="waitlist_id" value={person.waitlist_id} />
                    <input type="hidden" name="city" value={code} />
                    <p>
                      They are let in now, whatever the balance rule says. It can&apos;t be undone.
                    </p>
                    <SubmitButton className={button.primary}>Let them in now</SubmitButton>
                  </ActionForm>
                </div>
              ) : null}
            </li>
          ))}
        </ul>
      )}
      {list.waiting.length >= 200 ? (
        <p className="text-sm text-ink2">Only the 200 who have waited longest are listed.</p>
      ) : null}
    </div>
  );
}
