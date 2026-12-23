import type { Metadata } from "next";
import { MemberSearch } from "@/components/member-search";
import { PageHead } from "@/components/page-head";
import { requireStaff } from "@/lib/auth";
import { memberLookupRoles } from "@/lib/roles";

export const metadata: Metadata = { title: "Members" };

export default async function MembersPage() {
  await requireStaff(memberLookupRoles);
  return (
    <div className="space-y-6">
      <PageHead context="Find one person" title="Members" />
      <MemberSearch label="Phone number, first name or id" />
    </div>
  );
}
