import type { ReactNode } from "react";
import { AppShell } from "@/components/app-shell";
import { requirePartner } from "@/lib/auth";

export default async function PartnerLayout({ children }: { children: ReactNode }) {
  const { partner } = await requirePartner();
  return (
    <AppShell
      product="partner"
      subtitle={partner.name}
      items={[{ href: "/partner", label: "Overview" }]}
    >
      {children}
    </AppShell>
  );
}
