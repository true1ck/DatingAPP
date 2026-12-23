import type { Metadata } from "next";
import type { ReactNode } from "react";
import { ToolDocument } from "@/components/tool-document";
import "../globals.css";

// Every page gets a fresh script nonce, so none can be built in advance.
export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: { default: "Sign in · Mila", template: "%s · Mila" },
  robots: { index: false, follow: false },
};

export default function SignInLayout({ children }: { children: ReactNode }) {
  return (
    <ToolDocument>
      <main className="mx-auto flex min-h-screen w-full max-w-sm flex-col justify-center gap-6 px-6 py-10">
        {children}
      </main>
    </ToolDocument>
  );
}
