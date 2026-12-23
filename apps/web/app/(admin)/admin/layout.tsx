import type { ReactNode } from "react";
import { requireStaff } from "@/lib/auth";
import { SignOutButton } from "@/lib/sign-out-button";

export default async function AdminLayout({ children }: { children: ReactNode }) {
  await requireStaff();
  return (
    <div className="space-y-6">
      <header className="flex items-center justify-between">
        <strong>Admin</strong>
        <SignOutButton />
      </header>
      {children}
    </div>
  );
}
