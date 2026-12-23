import type { Metadata } from "next";
import { LegalPage } from "@/components/legal-page";
import { documents } from "@/lib/legal-documents";

export const metadata: Metadata = { title: "Refunds" };

export default function RefundsPage() {
  return <LegalPage sources={[documents.refunds]} />;
}
