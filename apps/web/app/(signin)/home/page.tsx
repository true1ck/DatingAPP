import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { button } from "@/components/button";
import { SignOutButton } from "@/components/sign-out-button";
import { Wordmark } from "@/components/wordmark";
import { homePath, requireViewer } from "@/lib/auth";

export const metadata: Metadata = { title: "Choose" };

/** Sends each role to its own area; someone with both chooses. */
export default async function HomePage() {
  const viewer = await requireViewer();
  const path = homePath(viewer);
  if (path !== "/home") redirect(path);

  return (
    <>
      <Wordmark />
      <h1 className="font-serif text-[44px] leading-none">Where to?</h1>
      <div className="flex flex-col gap-2">
        <Link href="/admin" className={button.primary}>
          Admin tool
        </Link>
        <Link href="/partner" className={button.quiet}>
          Partner dashboard: {viewer.partner?.name}
        </Link>
      </div>
      <SignOutButton />
    </>
  );
}
