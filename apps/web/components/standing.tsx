import { getDashboard } from "@/lib/partner/data";
import { getPublicConfig } from "@/lib/rpc/public";

/**
 * Tells a host when members can't see their events. A hold is never explained
 * here: the reason is for the person who calls them.
 */
export async function Standing() {
  const { partner } = await getDashboard();
  if (partner.events_visible) return null;
  const email = (await getPublicConfig())?.support_email;
  const write = email ? `write to us at ${email}` : "write to us";
  return (
    <p role="note" className="max-w-prose border-y border-t-danger border-b-hairline py-3 text-sm">
      <span className="font-medium">Members can&apos;t see your events. </span>
      {partner.on_hold
        ? `Your account is on hold. If you haven't heard from us, ${write}.`
        : partner.vetted
          ? `Please ${write}.`
          : `We haven't finished checking your account. You can write events and send them meanwhile; we approve them once the checks are done. Questions: ${write}.`}
    </p>
  );
}
