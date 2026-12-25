import type { Metadata } from "next";
import Link from "next/link";
import { textLink } from "@/components/button";
import { DeleteAccount } from "@/components/delete-account";
import { erasedAfter } from "@/lib/data-handling";
import { supabaseEnv } from "@/lib/env";
import { legalValues } from "@/lib/legal-values";
import { getPublicConfig } from "@/lib/rpc/public";

export const metadata: Metadata = { title: "Delete your account" };

const heading = "font-serif text-[28px] leading-tight";

export default async function DeleteAccountPage() {
  const { publicUrl, key } = supabaseEnv();
  const config = await getPublicConfig();
  const email = config?.support_email || legalValues.SUPPORT_EMAIL;
  const wait = erasedAfter(config?.data_handling ?? null);
  const write = email ? (
    <a href={`mailto:${email}`} className={`${textLink} break-all`}>
      {email}
    </a>
  ) : (
    <Link href="/contact" className={textLink}>
      our contact page
    </Link>
  );

  return (
    <div className="max-w-2xl space-y-6">
      <h1 className="font-serif text-[40px] leading-none wide:text-[52px]">Delete your account</h1>
      <p>
        In the Mila app, go to You, then Privacy. If you don&apos;t have the app any more, do it
        here.
      </p>
      <p className="text-sm text-ink2">
        If the app is asking you to agree to a changed privacy notice, Delete my account and
        Download my data are on that screen.
      </p>

      <noscript>
        <p className="border-y border-t-danger border-b-hairline py-3">
          This page needs JavaScript to delete an account. You can also write to us, below.
        </p>
      </noscript>
      <DeleteAccount url={publicUrl} apiKey={key} write={write} />

      <section aria-labelledby="happens" className="space-y-3">
        <h2 id="happens" className={heading}>
          What happens
        </h2>
        <ul className="list-disc space-y-1.5 pl-5">
          <li>
            Your profile is hidden at once. Your introductions and chats close, and booked dates and
            event places are cancelled.
          </li>
          <li>
            After {wait} your account is erased. Until then, signing in to the app lets you get it
            back.
          </li>
          <li>
            We keep a few things for longer, without your profile: payment and refund records (usually
            eight years), security and activity logs (at least one year), and encrypted backups until
            they run out (about 30 days).
          </li>
        </ul>
        <p>
          Want a copy of your data first? In the app, under You, then Privacy, choose to download it.
          The{" "}
          <Link href="/privacy" className={textLink}>
            privacy policy
          </Link>{" "}
          says more about what we keep.
        </p>
      </section>

      <section aria-labelledby="stuck" className="space-y-2">
        <h2 id="stuck" className={heading}>
          Can&apos;t get a code?
        </h2>
        <p>
          If you have lost your number, or we closed your account, write to {write} and we will delete
          it for you.
        </p>
      </section>
    </div>
  );
}
