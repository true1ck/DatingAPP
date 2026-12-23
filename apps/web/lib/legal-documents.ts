// The published texts, bundled at build time.
import childSafety from "@mila/copy/child-safety.md";
import communityRules from "@mila/copy/community-rules.md";
import consentNotice from "@mila/copy/consent-notice-v1.md";
import privacyPolicy from "@mila/copy/privacy-policy.md";
import refunds from "@mila/copy/refunds.md";
import safety from "@mila/copy/safety.md";
import terms from "@mila/copy/terms.md";

/** Matches the version in the consent notice's file name. */
export const CONSENT_NOTICE_VERSION = "v1";

export const documents = {
  childSafety,
  communityRules,
  // The notice sits inside the privacy page, so its headings move down one.
  consentNotice: consentNotice.replace(/^#/gm, "##"),
  privacyPolicy,
  refunds,
  safety,
  terms,
};
