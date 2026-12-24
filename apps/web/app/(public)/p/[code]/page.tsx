import type { Metadata } from "next";
import { InviteLanding, inviteMetadata } from "@/components/invite-landing";

export async function generateMetadata({ params }: PageProps<"/p/[code]">): Promise<Metadata> {
  return inviteMetadata((await params).code);
}

export default async function Page({ params }: PageProps<"/p/[code]">) {
  return <InviteLanding raw={(await params).code} prefix="p" />;
}
