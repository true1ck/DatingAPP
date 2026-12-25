import type { Metadata } from "next";
import { InviteLanding, inviteMetadata } from "@/components/invite-landing";
import { linkSource } from "@/lib/source";

export async function generateMetadata({ params }: PageProps<"/e/[code]">): Promise<Metadata> {
  return inviteMetadata((await params).code);
}

export default async function Page({ params, searchParams }: PageProps<"/e/[code]">) {
  const source = linkSource(await searchParams);
  return <InviteLanding raw={(await params).code} prefix="e" source={source} />;
}
