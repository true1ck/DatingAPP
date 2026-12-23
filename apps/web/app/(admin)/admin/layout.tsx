import type { ReactNode } from "react";
import { AppShell } from "@/components/app-shell";
import { requireStaff } from "@/lib/auth";
import { adminMenu } from "@/lib/roles";

export default async function AdminLayout({ children }: { children: ReactNode }) {
  const viewer = await requireStaff();
  return (
    <AppShell product="admin" subtitle={viewer.email ?? "Staff"} items={adminMenu(viewer.roles)}>
      {children}
    </AppShell>
  );
}
