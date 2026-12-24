import type { ReactNode } from "react";
import { Menu } from "./menu";
import { NavLink } from "./nav-link";
import { SignOutButton } from "./sign-out-button";
import { Wordmark } from "./wordmark";

type Props = {
  product: "admin" | "partner";
  /** Who is using it, shown under the wordmark. */
  subtitle: string;
  items: readonly { href: string; label: string }[];
  /** Under every page: where to turn for help. */
  footer?: ReactNode;
  children: ReactNode;
};

/** A 224px sidebar beside the page; a bar with a menu below 900px. */
export function AppShell({ product, subtitle, items, footer, children }: Props) {
  const links = (
    <ul className="space-y-0.5">
      {items.map((item) => (
        <li key={item.href}>
          <NavLink href={item.href} label={item.label} exact={item.href === `/${product}`} />
        </li>
      ))}
    </ul>
  );
  return (
    <div className="min-h-screen side:grid side:grid-cols-[224px_minmax(0,1fr)] print:block">
      <a
        href="#main"
        className="sr-only z-30 rounded-chip bg-ink px-3 py-2 text-paper focus:not-sr-only focus:absolute focus:top-2 focus:left-2"
      >
        Skip to content
      </a>

      <header className="relative flex items-center justify-between gap-3 border-b border-hairline px-4 py-3 side:hidden print:hidden">
        <div>
          <Wordmark suffix={product} />
          <p className="truncate text-xs text-ink2">{subtitle}</p>
        </div>
        <Menu>
          <nav aria-label="Sections">{links}</nav>
          <div className="mt-3 border-t border-hairline pt-3">
            <SignOutButton />
          </div>
        </Menu>
      </header>

      <header className="hidden border-r border-hairline px-4 py-6 side:flex side:flex-col print:hidden">
        <div className="mb-6 px-2.5">
          <Wordmark suffix={product} />
          <p className="mt-1 text-xs break-words text-ink2">{subtitle}</p>
        </div>
        <nav aria-label="Sections">{links}</nav>
        <div className="mt-8 px-2.5">
          <SignOutButton />
        </div>
      </header>

      <main id="main" className="min-w-0 px-4 py-6 wide:px-6 side:px-9 side:py-8">
        {children}
        {footer ? (
          <footer className="mt-12 border-t border-hairline pt-4 text-sm print:hidden">{footer}</footer>
        ) : null}
      </main>
    </div>
  );
}
