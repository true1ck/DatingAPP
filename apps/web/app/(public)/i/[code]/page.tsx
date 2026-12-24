import type { Metadata } from "next";
import { InviteLanding, inviteMetadata } from "@/components/invite-landing";

export async function generateMetadata({ params }: PageProps<"/i/[code]">): Promise<Metadata> {
  return inviteMetadata((await params).code);
}

export default async function Page({ params }: PageProps<"/i/[code]">) {
  return <InviteLanding raw={(await params).code} prefix="i" />;
}
