import type { Metadata } from "next";
import type { ReactNode } from "react";
import { ToolDocument } from "@/components/tool-document";
import "../globals.css";

// Every page gets a fresh script nonce, so none can be built in advance.
export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: { default: "Partner · Mila", template: "%s · Mila partner" },
  robots: { index: false, follow: false },
};

export default function PartnerDocument({ children }: { children: ReactNode }) {
  return <ToolDocument>{children}</ToolDocument>;
}
