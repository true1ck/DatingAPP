import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { button, textLink } from "@/components/button";
import { Notice } from "@/components/notice";
import { SignOutButton } from "@/components/sign-out-button";
import { Wordmark } from "@/components/wordmark";
import { requireViewer } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";
import { RemoveFactorForm, SecondFactorForm } from "./form";

export const metadata: Metadata = { title: "Second step" };

export default async function SecondFactorPage({ searchParams }: PageProps<"/admin/mfa">) {
  const viewer = await requireViewer();
  if (viewer.roles.length === 0) redirect("/no-access");
  if (viewer.sessionExpired) redirect("/login?status=expired");
  const { removed } = await searchParams;

  const supabase = await createClient();
  const [level, factors] = await Promise.all([
    supabase.auth.mfa.getAuthenticatorAssuranceLevel(),
    supabase.auth.mfa.listFactors(),
  ]);
  if (level.error) throw new Error(`assurance level failed: ${level.error.code}`);
  if (factors.error) throw new Error(`listFactors failed: ${factors.error.code}`);
  const factor = factors.data.totp[0]?.id ?? null;

  return (
    <>
      <Wordmark suffix="admin" />
      <h1 className="font-serif text-[44px] leading-none">Second step</h1>
      {removed ? <Notice>Your authenticator is removed from your account.</Notice> : null}
      {level.data.currentLevel === "aal2" && factor ? (
        <>
          <p>This session has passed the second step.</p>
          <Link href="/admin" className={button.primary}>
            Go to the admin tool
          </Link>
          <RemoveFactorForm factorId={factor} />
        </>
      ) : (
        <>
          <SecondFactorForm factorId={factor} optional={!viewer.needsSecondFactor} />
          {/* Where nothing is owed there is a way back that isn't signing out. */}
          {viewer.needsSecondFactor ? null : (
            <Link href="/admin" className={`${textLink} inline-flex min-h-11 items-center text-sm`}>
              Back to the admin tool
            </Link>
          )}
        </>
      )}
      <SignOutButton />
    </>
  );
}
