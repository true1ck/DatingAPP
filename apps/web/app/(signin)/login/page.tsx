import type { Metadata } from "next";
import Link from "next/link";
import { button, input, textLink } from "@/components/button";
import { ErrorNotice, Notice } from "@/components/notice";
import { SubmitButton } from "@/components/submit-button";
import { Wordmark } from "@/components/wordmark";
import { sendMagicLink } from "./actions";

export const metadata: Metadata = { title: "Sign in" };

const problems: Record<string, string> = {
  missing: "Enter your email address.",
  failed: "That link didn't work. It may have expired; ask for a new one.",
  expired: "Your staff session has ended. Sign in again.",
  signed_out: "You've been signed out. Sign in again.",
};

export default async function LoginPage({ searchParams }: PageProps<"/login">) {
  const { status } = await searchParams;
  const problem =
    typeof status === "string" && Object.hasOwn(problems, status) ? problems[status] : null;

  return (
    <>
      <Wordmark />
      <div>
        <h1 className="font-serif text-[44px] leading-none">Sign in</h1>
        <p className="mt-2 text-sm text-ink2">For partner hosts and staff. Members use the app.</p>
      </div>
      {status === "sent" ? (
        <Notice>If that address has access, a sign-in link is on its way.</Notice>
      ) : null}
      {problem ? <ErrorNotice>{problem}</ErrorNotice> : null}
      <form action={sendMagicLink} className="space-y-3">
        <div>
          <label htmlFor="email" className="mb-1 block text-xs font-medium text-ink2">
            Work email
          </label>
          <input id="email" name="email" type="email" autoComplete="email" required className={input} />
        </div>
        <SubmitButton className={`${button.primary} w-full`}>Email me a link</SubmitButton>
      </form>
      <p className="text-sm text-ink2">
        <Link href="/download" className={textLink}>
          Looking for the app?
        </Link>
      </p>
    </>
  );
}
