import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { button } from "@/components/button";
import { SignOutButton } from "@/components/sign-out-button";
import { Wordmark } from "@/components/wordmark";
import { requireViewer } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";
import { SecondFactorForm } from "./form";

export const metadata: Metadata = { title: "Second step" };

export default async function SecondFactorPage() {
  const viewer = await requireViewer();
  if (viewer.roles.length === 0) redirect("/no-access");
  if (viewer.sessionExpired) redirect("/login?status=expired");

  const supabase = await createClient();
  const [level, factors] = await Promise.all([
    supabase.auth.mfa.getAuthenticatorAssuranceLevel(),
    supabase.auth.mfa.listFactors(),
  ]);
  if (level.error) throw new Error(`assurance level failed: ${level.error.code}`);
  if (factors.error) throw new Error(`listFactors failed: ${factors.error.code}`);

  return (
    <>
      <Wordmark suffix="admin" />
      <h1 className="font-serif text-[44px] leading-none">Second step</h1>
      {level.data.currentLevel === "aal2" ? (
        <>
          <p>This session has passed the second step.</p>
          <Link href="/admin" className={button.primary}>
            Go to the admin tool
          </Link>
        </>
      ) : (
        <SecondFactorForm factorId={factors.data.totp[0]?.id ?? null} />
      )}
      <SignOutButton />
    </>
  );
}
