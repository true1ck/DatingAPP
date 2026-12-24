// How a host reaches Mila, on every page of the portal: the door of an event is
// no place to go looking for it.

import { legalValues } from "@/lib/legal-values";
import { getPublicConfig } from "@/lib/rpc/public";
import { textLink } from "./button";

export async function PartnerHelp() {
  const config = await getPublicConfig();
  const email = config?.support_email || legalValues.SUPPORT_EMAIL;
  const emergency = config?.emergency_number || "112";
  const safety = config?.safety_phone;
  const call = (number: string) => (
    <a href={`tel:${number.replace(/\s+/g, "")}`} className={textLink}>
      {number}
    </a>
  );
  return (
    <div className="max-w-prose space-y-1">
      <p>
        Need help?{" "}
        {email ? (
          <>
            Write to{" "}
            <a href={`mailto:${email}`} className={`${textLink} break-all`}>
              {email}
            </a>
            .
          </>
        ) : (
          "Ask the person who set up your account."
        )}
      </p>
      <p>
        If someone at an event is in danger, call {call(emergency)} first.
        {safety ? <> Then tell Mila on {call(safety)}.</> : null}
      </p>
    </div>
  );
}
