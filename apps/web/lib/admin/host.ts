import type { HostFacts } from "@/lib/admin/config";
import { onMilaHost } from "@/lib/env";
import { legalValues } from "@/lib/legal-values";

/** What this server knows about the host it runs on. */
export function hostFacts(): HostFacts {
  return {
    onHost: onMilaHost(),
    supportEmail: legalValues.SUPPORT_EMAIL,
    privacyEmail: legalValues.PRIVACY_CONTACT_EMAIL,
    grievanceEmail: legalValues.GRIEVANCE_OFFICER_EMAIL,
    legalName: legalValues.LEGAL_ENTITY_NAME,
    legalAddress: legalValues.LEGAL_ENTITY_ADDRESS,
  };
}
