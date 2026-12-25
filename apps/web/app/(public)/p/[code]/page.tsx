import type { Metadata } from "next";
import { InviteLanding, inviteMetadata } from "@/components/invite-landing";
import { linkSource } from "@/lib/source";

export async function generateMetadata({ params }: PageProps<"/p/[code]">): Promise<Metadata> {
  return inviteMetadata((await params).code);
}

export default async function Page({ params, searchParams }: PageProps<"/p/[code]">) {
  const source = linkSource(await searchParams);
  return <InviteLanding raw={(await params).code} prefix="p" source={source} />;
}
