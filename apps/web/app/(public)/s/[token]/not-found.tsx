import { button } from "@/components/button";
import { telUrl } from "@/lib/admin/safety";
import { getPublicConfig } from "@/lib/rpc/public";

/** Sent with status 404: an expired, stopped or wrong link all look the same. */
export default async function EndedShare() {
  const emergency = (await getPublicConfig())?.emergency_number || "112";
  return (
    <div className="max-w-xl space-y-4">
      <h1 className="font-serif text-[40px] leading-none text-balance wide:text-[52px]">
        This link has ended
      </h1>
      <p>
        It no longer shows anything. A link stops working 12 hours after the date starts, or sooner
        if the person turns it off or the date is cancelled. It can also mean the address was copied
        wrongly.
      </p>
      <p>
        If you&apos;re worried about someone, call them. If you think they are in danger, call{" "}
        {emergency}.
      </p>
      <a href={telUrl(emergency)} className={button.primary}>
        Call {emergency}
      </a>
    </div>
  );
}
