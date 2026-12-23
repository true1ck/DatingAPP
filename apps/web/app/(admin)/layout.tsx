import type { Metadata } from "next";
import type { ReactNode } from "react";
import { ToolDocument } from "@/components/tool-document";
import "../globals.css";

// Every page gets a fresh script nonce, so none can be built in advance.
export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: { default: "Admin · Mila", template: "%s · Mila admin" },
  robots: { index: false, follow: false },
};

export default function AdminDocument({ children }: { children: ReactNode }) {
  return <ToolDocument>{children}</ToolDocument>;
}
