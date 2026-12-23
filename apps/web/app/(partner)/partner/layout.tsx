import type { ReactNode } from "react";
import { requirePartner } from "@/lib/auth";
import { SignOutButton } from "@/lib/sign-out-button";

export default async function PartnerLayout({ children }: { children: ReactNode }) {
  await requirePartner();
  return (
    <div className="space-y-6">
      <header className="flex items-center justify-between">
        <strong>Partner dashboard</strong>
        <SignOutButton />
      </header>
      {children}
    </div>
  );
}
