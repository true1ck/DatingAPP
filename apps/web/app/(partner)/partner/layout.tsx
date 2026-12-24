import type { ReactNode } from "react";
import { AppShell } from "@/components/app-shell";
import { PartnerHelp } from "@/components/partner-help";
import { requirePartner } from "@/lib/auth";

const sections = [
  { href: "/partner", label: "Overview" },
  { href: "/partner/dates", label: "Dates" },
  { href: "/partner/events", label: "Events" },
  { href: "/partner/codes", label: "Codes" },
  { href: "/partner/earnings", label: "Earnings" },
  { href: "/partner/settings", label: "Settings" },
];

export default async function PartnerLayout({ children }: { children: ReactNode }) {
  const { partner } = await requirePartner();
  return (
    <AppShell product="partner" subtitle={partner.name} items={sections} footer={<PartnerHelp />}>
      {children}
    </AppShell>
  );
}
