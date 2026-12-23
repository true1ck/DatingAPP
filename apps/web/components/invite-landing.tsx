import type { ReactNode } from "react";
import { lookUpCode } from "@/lib/rpc/codes";
import { getCityName } from "@/lib/rpc/public";
import { normalizeCode, type CodeKind } from "@/lib/codes";
import { AppLinkButtons } from "./app-link";
import { CopyButton } from "./copy-button";

const titles: Record<CodeKind, string> = {
  invite: "You're invited to Mila",
  partner: "You're invited to Mila",
  event: "Your event invite",
};

function Frame({ title, children }: { title: string; children: ReactNode }) {
  return (
    <div className="max-w-xl space-y-6">
      <h1 className="font-serif text-[40px] leading-none wide:text-[52px]">{title}</h1>
      {children}
    </div>
  );
}

/** The page behind a shared code: /i, /p and /e links. */
export async function InviteLanding({ raw, prefix }: { raw: string; prefix: "i" | "p" | "e" }) {
  const answer = await lookUpCode(raw);

  if (answer.state === "unavailable") {
    return (
      <Frame title="We couldn't check that code">
        <p>Something went wrong on our side. Try this link again in a little while.</p>
      </Frame>
    );
  }

  // Every code that won't do reads the same, so codes can't be probed.
  if (answer.state === "invalid") {
    return (
      <Frame title="That code doesn't work">
        <p>
          It may have been used or have expired. You can still get the app and join the waitlist.
        </p>
        <AppLinkButtons path="/join" webPath="join" />
      </Frame>
    );
  }

  const code = normalizeCode(raw)!;
  const city = (await getCityName(answer.cityCode)) ?? "your city";
  return (
    <Frame title={titles[answer.kind]}>
      <p>
        {answer.kind === "event"
          ? `This code is for a Mila event in ${city}.`
          : `This code is for joining Mila in ${city}.`}{" "}
        Enter it in the app when you sign up.
      </p>
      <div className="flex flex-wrap items-center justify-between gap-3 border-y border-t-ink border-b-hairline py-5">
        <p className="font-serif text-[44px] leading-none tracking-wide break-all">
          <span className="sr-only">Your code: </span>
          {code}
        </p>
        <CopyButton text={code} label="Copy code" />
      </div>
      <AppLinkButtons path={`/${prefix}/${code}`} webPath={`join?code=${code}`} />
      <p className="text-sm text-ink2">Mila is for people aged 21 and over.</p>
    </Frame>
  );
}
