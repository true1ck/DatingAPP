import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { button } from "@/components/button";
import { SubmitButton } from "@/components/submit-button";
import { Wordmark } from "@/components/wordmark";
import { confirmLink } from "./actions";

export const metadata: Metadata = { title: "Sign in" };

// The one-time link is used by pressing the button, not by opening the page:
// chat apps and mail scanners open links to preview them.
export default async function ConfirmPage({ searchParams }: PageProps<"/auth/confirm">) {
  const { token_hash: token, type } = await searchParams;
  if (typeof token !== "string" || typeof type !== "string") redirect("/login?status=failed");

  return (
    <>
      <Wordmark />
      <h1 className="font-serif text-[44px] leading-none">One more step</h1>
      <p>Press the button to sign in with this link. It works once.</p>
      <form action={confirmLink}>
        <input type="hidden" name="token_hash" value={token} />
        <input type="hidden" name="type" value={type} />
        <SubmitButton className={`${button.primary} w-full`}>Sign in</SubmitButton>
      </form>
    </>
  );
}
