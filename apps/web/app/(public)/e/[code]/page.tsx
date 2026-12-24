import type { Metadata } from "next";
import { InviteLanding, inviteMetadata } from "@/components/invite-landing";

export async function generateMetadata({ params }: PageProps<"/e/[code]">): Promise<Metadata> {
  return inviteMetadata((await params).code);
}

export default async function Page({ params }: PageProps<"/e/[code]">) {
  return <InviteLanding raw={(await params).code} prefix="e" />;
}
