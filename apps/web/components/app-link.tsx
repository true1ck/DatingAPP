import Link from "next/link";
import { safeLink } from "@/lib/downloads";
import { button, textLink } from "./button";

/**
 * Buttons for a page reached through an app link. Most people who get here don't
 * have the app, so getting it comes first; opening it is for those who do, as a
 * link to a custom scheme does nothing without it. `path` is what the app should
 * show. A `code` is carried along, so that it isn't lost on the way.
 */
export function AppLinkButtons({
  path,
  webPath,
  code,
}: {
  path: string;
  webPath?: string;
  code?: string;
}) {
  const web = safeLink(process.env.WEB_APP_URL);
  return (
    <div className="space-y-3">
      <div className="flex flex-col gap-2 wide:flex-row">
        <Link href={code ? `/download?code=${code}` : "/download"} className={button.primary}>
          Get the app
        </Link>
        {web ? (
          <a href={`${web.replace(/\/?$/, "/")}${webPath ?? ""}`} className={button.quiet}>
            Continue in the browser
          </a>
        ) : null}
      </div>
      <p className="text-sm">
        {/* A custom scheme: next/link is for pages of this site. */}
        <a href={`mila://${path}`} className={textLink}>
          I have the app: open it
        </a>
      </p>
    </div>
  );
}
