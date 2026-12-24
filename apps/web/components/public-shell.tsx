import Link from "next/link";
import type { ReactNode } from "react";
import { legalValues } from "@/lib/legal-values";
import { Wordmark } from "./wordmark";

const footer = [
  ["/privacy", "Privacy"],
  ["/terms", "Terms"],
  ["/community-rules", "Community rules"],
  ["/refunds", "Refunds"],
  ["/safety", "Safety"],
  ["/child-safety", "Child safety"],
  ["/contact", "Contact"],
  ["/cafes", "For cafés and hosts"],
  ["/delete-account", "Delete account"],
  ["/login", "Partner and staff sign in"],
] as const;

const item = "inline-flex min-h-11 items-center underline-offset-4 hover:underline";

export function PublicShell({ children }: { children: ReactNode }) {
  return (
    <div className="mx-auto flex min-h-screen w-full max-w-5xl flex-col px-5 wide:px-8">
      <a
        href="#main"
        className="sr-only rounded-chip bg-ink px-3 py-2 text-paper focus:not-sr-only focus:absolute focus:top-2 focus:left-2"
      >
        Skip to content
      </a>
      <header className="flex items-center justify-between gap-4 border-b border-hairline py-3">
        <Link href="/" aria-label="Mila, home" className="inline-flex min-h-11 items-center">
          <Wordmark />
        </Link>
        <nav aria-label="Main" className="flex gap-5 text-sm">
          <Link href="/safety" className={item}>
            Safety
          </Link>
          <Link href="/download" className={item}>
            Get the app
          </Link>
        </nav>
      </header>
      <main id="main" className="flex-1 py-10">
        {children}
      </main>
      <footer className="border-t border-hairline py-6 text-xs text-ink2">
        <nav aria-label="Legal" className="flex flex-wrap gap-x-5">
          {footer.map(([href, label]) => (
            <Link key={href} href={href} className={item}>
              {label}
            </Link>
          ))}
        </nav>
        {legalValues.LEGAL_ENTITY_NAME ? <p>{legalValues.LEGAL_ENTITY_NAME}</p> : null}
      </footer>
    </div>
  );
}
