import type { Metadata } from "next";
import { button, textLink } from "@/components/button";
import { CopyButton } from "@/components/copy-button";
import { normalizeCode } from "@/lib/codes";
import { downloads } from "@/lib/downloads";
import { fileSize } from "@/lib/format";
import { legalValues } from "@/lib/legal-values";
import { getPublicConfig } from "@/lib/rpc/public";
import { linkSource, withSource } from "@/lib/source";

export const metadata: Metadata = { title: "Get the app" };

export default async function DownloadPage({ searchParams }: PageProps<"/download">) {
  // Carried from an invite page, so that it is to hand when they sign up.
  const query = await searchParams;
  const given = query.code;
  const source = linkSource(query);
  const code = typeof given === "string" ? normalizeCode(given) : null;
  const config = await getPublicConfig();
  const { play, apk, appStore, web } = downloads(config?.store_url, process.env);
  const android = play || apk;
  const iphone = appStore || web;
  const email = config?.support_email || legalValues.SUPPORT_EMAIL;

  return (
    <div className="max-w-2xl space-y-10">
      <div>
        <h1 className="font-serif text-[40px] leading-none wide:text-[52px]">Get the app</h1>
        <p className="mt-3 text-ink2">
          For people aged {config?.min_join_age ?? 21} and over. You&apos;ll need a phone number
          that can receive a text.
        </p>
      </div>

      {code ? (
        <div className="flex flex-wrap items-center justify-between gap-3 border-y border-t-ink border-b-hairline py-4">
          <p>
            Your invite code is <span className="font-medium break-all">{code}</span>. Enter it when
            you sign up.
          </p>
          <CopyButton text={code} label="Copy code" />
        </div>
      ) : null}

      {!android && !iphone ? (
        <p className="border-y border-t-ink border-b-hairline py-6">
          The app isn&apos;t available to download yet.
          {email ? (
            <>
              {" "}
              <a href={`mailto:${email}`} className={textLink}>
                Write to us
              </a>{" "}
              and we&apos;ll tell you when it is.
            </>
          ) : null}
        </p>
      ) : null}

      {android ? (
        <section aria-labelledby="android" className="border-t border-ink pt-4">
          <h2 id="android" className="font-serif text-[30px]">
            Android
          </h2>
          {play ? (
            <p className="mt-3">
              <a href={play} className={button.primary}>
                Get it on Google Play
              </a>
            </p>
          ) : null}
          {apk ? (
            <>
              <p className="mt-3">
                <a href={apk.url} className={button.primary}>
                  Download the Android app
                </a>
              </p>
              <p className="mt-2 text-xs text-ink2">
                {["APK file", apk.version ? `version ${apk.version}` : null, apk.size ? fileSize(apk.size) : null]
                  .filter(Boolean)
                  .join(" · ")}
              </p>
              <ol className="mt-4 list-decimal space-y-1.5 pl-5">
                <li>Open the downloaded file.</li>
                <li>
                  Android will say your browser isn&apos;t allowed to install apps. Choose Settings,
                  turn on &quot;Allow from this source&quot;, then go back.
                </li>
                <li>Tap Install. You can turn the setting off again afterwards.</li>
              </ol>
              {apk.sha256 ? (
                <p className="mt-4 text-xs text-ink2">
                  To check the file, its SHA-256 is{" "}
                  <code className="break-all text-ink">{apk.sha256}</code>
                </p>
              ) : null}
            </>
          ) : null}
        </section>
      ) : null}

      {iphone ? (
        <section aria-labelledby="iphone" className="border-t border-ink pt-4">
          <h2 id="iphone" className="font-serif text-[30px]">
            iPhone
          </h2>
          {appStore ? (
            <p className="mt-3">
              <a href={appStore} className={button.primary}>
                Get it for iPhone
              </a>
            </p>
          ) : web ? (
            <>
              <p className="mt-3">
                <a href={withSource(web, source)} className={button.primary}>
                  Open Mila in the browser
                </a>
              </p>
              <ol className="mt-4 list-decimal space-y-1.5 pl-5">
                <li>Open the link above in Safari.</li>
                <li>Tap the Share button.</li>
                <li>Choose Add to Home Screen. Mila then opens like an app.</li>
              </ol>
              <p className="mt-3 text-sm text-ink2">
                The browser version doesn&apos;t send notifications yet, so look in on the day
                introductions arrive.
              </p>
            </>
          ) : null}
        </section>
      ) : null}
    </div>
  );
}
