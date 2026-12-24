import type { Metadata } from "next";
import Link from "next/link";
import { Badge } from "@/components/badge";
import { textLink } from "@/components/button";
import { MemberSearch } from "@/components/member-search";
import { Empty, ErrorNotice, Notice } from "@/components/notice";
import { PageHead } from "@/components/page-head";
import { cityName } from "@/lib/admin/cities";
import { memberError, memberNotice, stateWords, type MembersByState } from "@/lib/admin/members";
import { requireStaff } from "@/lib/auth";
import { rpcCode } from "@/lib/errors";
import { formatDate } from "@/lib/format";
import { memberLookupRoles } from "@/lib/roles";
import { getCities } from "@/lib/rpc/cities";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = { title: "Members" };

export default async function MembersPage({ searchParams }: PageProps<"/admin/members">) {
  await requireStaff(memberLookupRoles);
  const { state, done } = await searchParams;
  // Said here when the member's own page is gone.
  const notice = memberNotice(done);
  const asked = typeof state === "string" && state ? state : undefined;
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_members_by_state", { state: asked });
  if (error) return <ErrorNotice>{memberError(rpcCode(error))}</ErrorNotice>;
  const listed = data as unknown as MembersByState;
  const cities = await getCities();
  const counts = Object.entries(listed.counts).sort(([a], [b]) => a.localeCompare(b));

  return (
    <div className="space-y-6">
      <PageHead context="Find one person, or see who has got how far" title="Members" />
      {notice ? <Notice>{notice}</Notice> : null}
      <MemberSearch label="Phone number, first name or id" cities={cities} />

      <section aria-labelledby="states" className="space-y-3">
        <h2 id="states" className="border-b border-ink pb-1 font-serif text-[28px] leading-tight">
          Where people are
        </h2>
        {counts.length === 0 ? <p className="text-sm text-ink2">Nobody has joined yet.</p> : null}
        <nav aria-label="By state" className="flex flex-wrap gap-x-5">
          {counts.map(([key, count]) => (
            <Link
              key={key}
              href={{ pathname: "/admin/members", query: { state: key } }}
              aria-current={key === asked ? "page" : undefined}
              className={`${textLink} inline-flex min-h-11 items-center text-sm aria-[current=page]:font-semibold side:min-h-9`}
            >
              {stateWords(key)} ({count})
            </Link>
          ))}
        </nav>
        {asked ? (
          listed.members.length === 0 ? (
            <Empty>Nobody is at this step.</Empty>
          ) : (
            <ul aria-label={stateWords(asked)} className="border-t border-ink">
              {listed.members.map((member) => (
                <li key={member.id} className="border-b border-hairline py-2 text-sm">
                  <Link href={`/admin/members/${member.id}`} className={textLink}>
                    {member.first_name || "No name yet"}
                  </Link>{" "}
                  · {member.phone_e164 ?? "no phone"}
                  {member.city_code ? ` · ${cityName(cities, member.city_code)}` : ""} · joined{" "}
                  {formatDate(member.created_at)}
                  {member.last_active_at ? ` · last active ${formatDate(member.last_active_at)}` : ""}{" "}
                  {member.is_test ? <Badge>Test</Badge> : null}
                </li>
              ))}
            </ul>
          )
        ) : null}
        {asked && listed.members.length >= 100 ? (
          <p className="text-sm text-ink2">Only the 100 newest are listed.</p>
        ) : null}
      </section>
    </div>
  );
}
