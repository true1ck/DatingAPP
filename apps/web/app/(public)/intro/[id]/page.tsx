import type { Metadata } from "next";
import { AppOnly } from "@/components/app-only";
import { isUuid } from "@/lib/codes";

export const metadata: Metadata = { title: "Open in the app", robots: { index: false } };

export default async function Page({ params }: PageProps<"/intro/[id]">) {
  const { id } = await params;
  return (
    <AppOnly
      title="This is in the app"
      text="Open Mila to see it. You'll need to be signed in."
      path={isUuid(id) ? `/intro/${id}` : "/intros"}
    />
  );
}
