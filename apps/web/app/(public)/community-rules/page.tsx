import type { Metadata } from "next";
import { LegalPage } from "@/components/legal-page";
import { documents } from "@/lib/legal-documents";

export const metadata: Metadata = { title: "Community rules" };

export default function CommunityRulesPage() {
  return <LegalPage sources={[documents.communityRules]} />;
}
