import type { Metadata } from "next";
import Link from "next/link";
import { button, textLink } from "@/components/button";
import { legalValues } from "@/lib/legal-values";
import { getPublicConfig } from "@/lib/rpc/public";

export const metadata: Metadata = {
  title: "For cafés and hosts",
  description: "Take first dates at your café, or host events where Mila members meet.",
};

const heading = "font-serif text-[30px]";
const list = "mt-3 list-disc space-y-2 pl-5";

export default async function CafesPage() {
  const config = await getPublicConfig();
  const email = config?.support_email || legalValues.SUPPORT_EMAIL;
  const age = config?.min_join_age ?? 21;

  return (
    <div className="max-w-2xl space-y-10">
      <div>
        <h1 className="font-serif text-[40px] leading-none wide:text-[52px]">For cafés and hosts</h1>
        <p className="mt-3 text-ink2">
          Mila is a dating app for people aged {age} and over. First dates are booked at partner
          cafés, and members meet at events that local hosts run.
        </p>
      </div>

      <section aria-labelledby="cafes" className="border-t border-ink pt-4">
        <h2 id="cafes" className={heading}>
          Cafés
        </h2>
        <ul className={list}>
          <li>We agree the times you can hold a table for two, and a short order for a first date.</li>
          <li>
            When a date is booked there, we email you both first names, the time and the order.
            Nothing else about them.
          </li>
          <li>If it is cancelled, we email you again.</li>
          <li>With a partner sign-in you see coming tables and can say you can&apos;t host one.</li>
        </ul>
      </section>

      <section aria-labelledby="hosts" className="border-t border-ink pt-4">
        <h2 id="hosts" className={heading}>
          Clubs, communities and event hosts
        </h2>
        <ul className={list}>
          <li>Put up a run, a quiz or an evening. Members in your city sign up.</li>
          <li>See who is coming by first name, and check them in at the door with your phone.</li>
          <li>Bring your own people with a link or a QR code, under your name.</li>
          <li>We check every host, and look at each event before members see it.</li>
        </ul>
      </section>

      <section aria-labelledby="write" className="border-t border-ink pt-4">
        <h2 id="write" className={heading}>
          Get in touch
        </h2>
        <p className="mt-3">
          Tell us the name of your café or group, where it is, and how to reach you. What it takes
          and what you get is agreed with you before anything starts.
        </p>
        <p className="mt-4">
          {email ? (
            <a
              href={`mailto:${email}?subject=${encodeURIComponent("Hosting with Mila")}`}
              className={button.primary}
            >
              Write to us
            </a>
          ) : (
            <Link href="/contact" className={button.primary}>
              Contact us
            </Link>
          )}
        </p>
        {email ? <p className="mt-2 text-sm break-all text-ink2">{email}</p> : null}
        <p className="mt-4 text-sm">
          Already a partner?{" "}
          <Link href="/login" className={textLink}>
            Sign in
          </Link>
        </p>
      </section>
    </div>
  );
}
