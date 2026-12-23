import Link from "next/link";
import { safeLink } from "@/lib/downloads";
import { button } from "./button";

/**
 * Buttons for a page reached through an app link without the app: open it, get
 * it, or carry on in the browser. `path` is what the app should show.
 */
export function AppLinkButtons({ path, webPath }: { path: string; webPath?: string }) {
  const web = safeLink(process.env.WEB_APP_URL);
  return (
    <div className="flex flex-col gap-2 wide:flex-row">
      {/* A custom scheme: next/link is for pages of this site. */}
      <a href={`mila://${path}`} className={button.primary}>
        Open the app
      </a>
      <Link href="/download" className={button.quiet}>
        Get the app
      </Link>
      {web ? (
        <a href={`${web.replace(/\/?$/, "/")}${webPath ?? ""}`} className={button.quiet}>
          Continue in the browser
        </a>
      ) : null}
    </div>
  );
}
