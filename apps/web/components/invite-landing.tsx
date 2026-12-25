import type { Metadata } from "next";
import type { ReactNode } from "react";
import { lookUpCode } from "@/lib/rpc/codes";
import { getCityName } from "@/lib/rpc/public";
import { inviteWords, normalizeCode, WHAT_MILA_IS, whenAndWhere } from "@/lib/codes";
import { formatDate, formatTime } from "@/lib/format";
import { AppLinkButtons } from "./app-link";
import { CopyButton } from "./copy-button";

/** The title and preview of a shared link; codes stay out of search. */
export async function inviteMetadata(raw: string): Promise<Metadata> {
  const { title, description } = inviteWords(await lookUpCode(raw));
  return {
    title,
    description,
    robots: { index: false },
    openGraph: { siteName: "Mila", type: "website", title, description },
  };
}

function Frame({ title, children }: { title: string; children: ReactNode }) {
  return (
    <div className="max-w-xl space-y-6">
      <h1 className="font-serif text-[40px] leading-none wide:text-[52px]">{title}</h1>
      {children}
    </div>
  );
}

/** The page behind a shared code: /i, /p and /e links. */
export async function InviteLanding({
  raw,
  prefix,
  source,
}: {
  raw: string;
  prefix: "i" | "p" | "e";
  source: string | null;
}) {
  const answer = await lookUpCode(raw);

  if (answer.state === "unavailable") {
    return (
      <Frame title="We couldn't check that code">
        <p>Something went wrong on our side. Try this link again in a little while.</p>
      </Frame>
    );
  }

  if (answer.state === "cancelled") {
    return (
      <Frame title="This event was cancelled">
        <div>
          {answer.title ? (
            <p className="font-serif text-[28px] leading-tight break-words">{answer.title}</p>
          ) : null}
          <p className="mt-1 text-sm">
            It was to be on {formatDate(answer.startsAt)} at {formatTime(answer.startsAt)}.
          </p>
        </div>
        <p>This code no longer works. You can still get the app and join the waitlist.</p>
        <p>{WHAT_MILA_IS}</p>
        <AppLinkButtons path="/join" webPath="join" source={source} />
      </Frame>
    );
  }

  // Every other code that won't do reads the same, so codes can't be probed.
  if (answer.state === "invalid") {
    return (
      <Frame title="That code doesn't work">
        <p>
          It may have been used or have expired. You can still get the app and join the waitlist.
        </p>
        <p>{WHAT_MILA_IS}</p>
        <AppLinkButtons path="/join" webPath="join" source={source} />
      </Frame>
    );
  }

  const code = normalizeCode(raw)!;
  const city = (await getCityName(answer.cityCode)) ?? "your city";
  const { event } = answer;
  return (
    <Frame title={inviteWords(answer).title}>
      <p>{WHAT_MILA_IS}</p>
      {event ? (
        <div>
          <p className="font-serif text-[28px] leading-tight break-words">{event.title}</p>
          <p className="mt-1 text-sm break-words">{whenAndWhere(event)}</p>
        </div>
      ) : null}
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
      <AppLinkButtons
        path={`/${prefix}/${code}`}
        webPath={`join?code=${code}`}
        code={code}
        source={source}
      />
    </Frame>
  );
}
