import type { Metadata } from "next";
import { LegalPage } from "@/components/legal-page";
import { CONSENT_NOTICE_VERSION, documents } from "@/lib/legal-documents";
import { getPublicConfig } from "@/lib/rpc/public";

export const metadata: Metadata = { title: "Privacy" };

// The policy links down to the notice.
const notice = `<span id="notice"></span>\n\n${documents.consentNotice}`;

export default async function PrivacyPage() {
  const config = await getPublicConfig();
  // The app records consent to the version the database names.
  if (config && config.consent_notice_version !== CONSENT_NOTICE_VERSION) {
    console.error("consent notice version differs from the database", {
      database: config.consent_notice_version,
      published: CONSENT_NOTICE_VERSION,
    });
  }
  return <LegalPage sources={[documents.privacyPolicy, notice]} />;
}
