import type { Metadata } from "next";
import { PageHead } from "@/components/page-head";
import { requirePartner } from "@/lib/auth";

export const metadata: Metadata = { title: "Overview" };

export default async function PartnerHome() {
  const { partner } = await requirePartner();
  return (
    <div className="space-y-4">
      <PageHead context="Partner dashboard" title={partner.name} />
      <p>Events, codes and earnings aren&apos;t here yet.</p>
    </div>
  );
}
