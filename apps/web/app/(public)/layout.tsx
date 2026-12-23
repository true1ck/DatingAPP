import type { Metadata, Viewport } from "next";
import type { ReactNode } from "react";
import { fontVariables } from "@/app/fonts";
import { PublicShell } from "@/components/public-shell";
import { siteUrl } from "@/lib/env";
import "../globals.css";

// Every page gets a fresh script nonce, so none can be built in advance.
export const dynamic = "force-dynamic";

const description =
  "A dating app for people 21 and over: one or two introductions a week, and a first date at a café.";

export function generateMetadata(): Metadata {
  return {
    metadataBase: new URL(siteUrl()),
    title: { default: "Mila", template: "%s · Mila" },
    description,
    openGraph: { siteName: "Mila", title: "Mila", description, type: "website" },
  };
}

export const viewport: Viewport = { colorScheme: "light dark" };

export default function PublicDocument({ children }: { children: ReactNode }) {
  return (
    <html lang="en" className={fontVariables}>
      <body>
        <PublicShell>{children}</PublicShell>
      </body>
    </html>
  );
}
