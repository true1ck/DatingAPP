import type { Metadata } from "next";
import { InviteLanding, inviteMetadata } from "@/components/invite-landing";
import { linkSource } from "@/lib/source";

export async function generateMetadata({ params }: PageProps<"/i/[code]">): Promise<Metadata> {
  return inviteMetadata((await params).code);
}

export default async function Page({ params, searchParams }: PageProps<"/i/[code]">) {
  const source = linkSource(await searchParams);
  return <InviteLanding raw={(await params).code} prefix="i" source={source} />;
}
