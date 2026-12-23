import type { Metadata } from "next";
import Link from "next/link";
import { textLink } from "@/components/button";
import { legalValues } from "@/lib/legal-values";
import { getPublicConfig } from "@/lib/rpc/public";

export const metadata: Metadata = { title: "Contact" };

function Person({ role, name, email }: { role: string; name?: string; email?: string }) {
  return (
    <div className="border-b border-hairline py-4">
      <dt className="text-xs text-ink2">{role}</dt>
      <dd className="mt-1">
        {name ? <span className="block">{name}</span> : null}
        {email ? (
          <a href={`mailto:${email}`} className={`${textLink} break-all`}>
            {email}
          </a>
        ) : (
          <span className="text-ink2">Not set up yet.</span>
        )}
      </dd>
    </div>
  );
}

export default async function ContactPage() {
  // What the owner has set in the database, or else what the site was built with.
  const config = await getPublicConfig();
  return (
    <div className="max-w-2xl space-y-6">
      <h1 className="font-serif text-[40px] leading-none wide:text-[52px]">Contact</h1>
      <p>
        In danger now? Call{" "}
        <a href={`tel:${config?.emergency_number || "112"}`} className={textLink}>
          {config?.emergency_number || "112"}
        </a>
        .
      </p>
      <dl className="border-t border-ink">
        <Person role="Help and support" email={config?.support_email || legalValues.SUPPORT_EMAIL} />
        <Person
          role="Privacy questions"
          name={config?.privacy_contact.name}
          email={config?.privacy_contact.email || legalValues.PRIVACY_CONTACT_EMAIL}
        />
        <Person
          role="Grievance officer (complaints)"
          name={config?.grievance_officer.name || legalValues.GRIEVANCE_OFFICER_NAME}
          email={config?.grievance_officer.email || legalValues.GRIEVANCE_OFFICER_EMAIL}
        />
      </dl>
      <p>
        Members can also write from the app, under You, then Help. We aim to acknowledge a complaint
        within 24 hours and resolve it within 15 days.
      </p>
      <p>
        To delete your account without the app, use{" "}
        <Link href="/delete-account" className={textLink}>
          delete your account
        </Link>
        .
      </p>
    </div>
  );
}
