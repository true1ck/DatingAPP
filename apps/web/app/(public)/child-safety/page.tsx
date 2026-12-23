import type { Metadata } from "next";
import { LegalPage } from "@/components/legal-page";
import { documents } from "@/lib/legal-documents";

export const metadata: Metadata = { title: "Child safety" };

export default function Page() {
  return <LegalPage sources={[documents.childSafety]} />;
}
