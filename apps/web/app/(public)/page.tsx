import Link from "next/link";
import { button, textLink } from "@/components/button";
import { datePassOf, homePriceLine } from "@/lib/date-pass";
import { downloads } from "@/lib/downloads";
import { formatClock, weekdayName } from "@/lib/format";
import { legalValues } from "@/lib/legal-values";
import { getOpenCities, getPublicConfig } from "@/lib/rpc/public";
import { linkSource, withSource } from "@/lib/source";

export default async function Home({ searchParams }: PageProps<"/">) {
  const [config, cities] = await Promise.all([getPublicConfig(), getOpenCities()]);
  const source = linkSource(await searchParams);
  const day = weekdayName(config?.drop_weekday ?? 4);
  const time = formatClock(config?.drop_time ?? "20:00");
  const hours = config?.intro_window_hours ?? 48;
  const age = config?.min_join_age ?? 21;
  const where = cities?.length ? new Intl.ListFormat("en-IN").format(cities) : null;
  // The waitlist is in the app, so it is offered only when there is an app to get.
  const appOut = Object.values(downloads(config?.store_url, process.env)).some(Boolean);
  const email = config?.support_email || legalValues.SUPPORT_EMAIL;
  const price = homePriceLine(datePassOf(config));

  const steps = [
    {
      title: "Join once",
      text: "Sign up with an invite or take a place on the waitlist. We check your ID, then ask about you and who you hope to meet.",
    },
    {
      title: `${day}, ${time}`,
      text: `One or two introductions, each with a short note on why you might get on. You have ${hours} hours to answer.`,
    },
    {
      title: "If you both say yes",
      text: "Pick a time at a partner café. No weeks of messaging first.",
    },
    {
      title: "On the date",
      text: "The app checks how it is going, and help is one tap away.",
    },
    {
      title: "Afterwards",
      text: "Say how it went. It shapes who we suggest next.",
    },
  ];

  return (
    <div className="space-y-16">
      <section className="max-w-3xl">
        <h1 className="font-serif text-[46px] leading-[0.98] text-balance wide:text-[68px]">
          One or two people a week, worth meeting.
        </h1>
        <p className="mt-5 max-w-xl text-lg text-ink2">
          Mila is a dating app for people aged {age} and over{where ? ` in ${where}` : ""}. No
          swiping: a few introductions each week, and a real first date at a café.
        </p>
        <div className="mt-7 flex flex-wrap gap-3">
          <Link href={withSource("/download", source)} className={button.primary}>
            Get the app
          </Link>
          <Link href="/safety" className={button.quiet}>
            How we keep it safe
          </Link>
        </div>
        {price ? <p className="mt-4 text-sm text-ink2">{price}</p> : null}
      </section>

      <section aria-labelledby="how">
        <h2 id="how" className="font-serif text-[34px]">
          How it works
        </h2>
        <ol className="mt-4 border-t border-ink">
          {steps.map((step, index) => (
            <li
              key={step.title}
              className="grid grid-cols-[2.5rem_minmax(0,1fr)] gap-x-3 border-b border-hairline py-4 wide:grid-cols-[4rem_14rem_minmax(0,1fr)]"
            >
              <span aria-hidden="true" className="font-serif text-[30px] leading-none">
                {index + 1}
              </span>
              <h3 className="font-medium">{step.title}</h3>
              <p className="col-start-2 text-ink2 wide:col-start-3">{step.text}</p>
            </li>
          ))}
        </ol>
        <p className="mt-3 text-sm text-ink2">
          Some weeks there may be nobody we would put forward. We would rather say so.
        </p>
      </section>

      <section aria-labelledby="safety" className="max-w-2xl">
        <h2 id="safety" className="font-serif text-[34px]">
          Safety comes first
        </h2>
        <ul className="mt-4 list-disc space-y-2 pl-5">
          <li>Members are checked before anyone sees them.</li>
          <li>First dates are at a partner café, in public.</li>
          <li>You can report or block anyone, and urgent reports are looked at first.</li>
          <li>Your phone number and surname are never shown to other members.</li>
        </ul>
        <p className="mt-4">
          <Link href="/safety" className={textLink}>
            Read the safety advice
          </Link>
        </p>
      </section>

      {where ? (
        <section aria-labelledby="cities">
          <h2 id="cities" className="font-serif text-[34px]">
            Where we are
          </h2>
          <p className="mt-2">
            Open now in {where}. Somewhere else?{" "}
            {appOut ? (
              "Join the waitlist in the app."
            ) : (
              <>
                The app isn&apos;t out yet.{" "}
                {email ? (
                  <a href={`mailto:${email}`} className={textLink}>
                    Write to us
                  </a>
                ) : (
                  <Link href="/contact" className={textLink}>
                    Write to us
                  </Link>
                )}{" "}
                and we&apos;ll tell you when it is.
              </>
            )}
          </p>
        </section>
      ) : null}
    </div>
  );
}
