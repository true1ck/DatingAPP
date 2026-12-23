import type { Metadata } from "next";
import Link from "next/link";
import { button } from "@/components/button";
import { SignOutButton } from "@/components/sign-out-button";
import { Wordmark } from "@/components/wordmark";
import { getViewer } from "@/lib/auth";

export const metadata: Metadata = { title: "No access" };

export default async function NoAccessPage() {
  const viewer = await getViewer();
  return (
    <>
      <Wordmark />
      <h1 className="font-serif text-[44px] leading-none">No access</h1>
      <p>This account isn&apos;t set up for the partner dashboard or the admin tool.</p>
      <p>Ask the person who runs Mila to add your email address, then sign in again.</p>
      {viewer ? (
        <div className="space-y-3">
          {viewer.email ? <p className="text-xs text-ink2">Signed in as {viewer.email}</p> : null}
          <SignOutButton />
        </div>
      ) : (
        <Link href="/login" className={button.quiet}>
          Sign in
        </Link>
      )}
    </>
  );
}
