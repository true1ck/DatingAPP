import type { Metadata } from "next";
import { textLink } from "@/components/button";
import { Terms } from "@/components/event-facts";
import { PageHead } from "@/components/page-head";
import { kindLabel, sharePercent } from "@/lib/admin/partners";
import { requirePartner } from "@/lib/auth";
import { legalValues } from "@/lib/legal-values";
import { getDashboard } from "@/lib/partner/data";
import { getCityName, getPublicConfig } from "@/lib/rpc/public";

export const metadata: Metadata = { title: "Settings" };

export default async function SettingsPage() {
  const viewer = await requirePartner();
  const [board, config] = await Promise.all([getDashboard(), getPublicConfig()]);
  const { partner } = board;
  const city = (await getCityName(partner.city_code)) ?? partner.city_code;
  const contact = config?.support_email || legalValues.SUPPORT_EMAIL;
  return (
    <div className="space-y-6">
      <PageHead context="What we have on file for you" title="Settings" />
      <Terms
        items={[
          ["Name", partner.name],
          ["Kind", kindLabel(partner.kind)],
          ["City", city],
          ["Your share", `${sharePercent(partner.share_bps)} of date passes`],
          ["For", `${partner.share_months} months after a member joins`],
          ["Signed in as", viewer.email ?? "No email"],
        ]}
      />
      <p className="max-w-prose text-sm">
        To change any of these, or to add someone who checks guests in,{" "}
        {contact ? (
          <>
            write to{" "}
            <a href={`mailto:${contact}`} className={`${textLink} break-all`}>
              {contact}
            </a>
            .
          </>
        ) : (
          "ask the person who set up your account."
        )}
      </p>
    </div>
  );
}
