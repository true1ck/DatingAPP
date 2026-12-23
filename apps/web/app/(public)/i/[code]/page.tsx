import type { Metadata } from "next";
import { InviteLanding } from "@/components/invite-landing";

export const metadata: Metadata = { title: "Invite", robots: { index: false } };

export default async function Page({ params }: PageProps<"/i/[code]">) {
  return <InviteLanding raw={(await params).code} prefix="i" />;
}
