import type { Metadata } from "next";
import Link from "next/link";
import { button } from "@/components/button";
import { SignOutButton } from "@/components/sign-out-button";
import { Wordmark } from "@/components/wordmark";
import { getViewer } from "@/lib/auth";
import { noAccess } from "@/lib/roles";

export const metadata: Metadata = { title: "No access" };

export default async function NoAccessPage() {
  const viewer = await getViewer();
  const { say, home } = noAccess({
    roles: viewer?.roles ?? [],
    partner: Boolean(viewer?.partner),
  });
  return (
    <>
      <Wordmark />
      <h1 className="font-serif text-[44px] leading-none">No access</h1>
      <p>{say}</p>
      {home ? (
        <Link href={home.href} className={button.primary}>
          {home.label}
        </Link>
      ) : (
        <p>Ask the person who runs Mila to add your email address or switch it back on, then sign in again.</p>
      )}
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
