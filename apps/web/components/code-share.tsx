// A code and its link, to copy or to save as a QR picture.

import { button } from "@/components/button";
import Link from "next/link";
import { CopyButton } from "@/components/copy-button";
import { ShareButton } from "@/components/share-button";
import { codeState } from "@/lib/partner/codes";
import type { PartnerCode } from "@/lib/rpc/partners";

/** Share, copy and print, for a code that has a link. */
export function ShareButtons({ code }: { code: PartnerCode }) {
  if (!code.url) return null;
  return (
    <div className="flex flex-wrap gap-2">
      <ShareButton url={code.url} label="Share" />
      <CopyButton text={code.url} label="Copy link" />
      {/* A file, not a page: a plain link, so the browser saves it. */}
      <a href={`/partner/codes/${code.code}/qr`} download className={button.quiet}>
        Download QR<span className="sr-only"> for {code.code}</span>
      </a>
      <Link href={`/partner/codes/${code.code}/sheet`} className={button.quiet}>
        Sheet to print<span className="sr-only"> for {code.code}</span>
      </Link>
    </div>
  );
}

export function CodeShare({ code }: { code: PartnerCode }) {
  return (
    <div className="space-y-2 border-b border-hairline pb-3">
      <p className="text-sm break-all">{code.url ?? `Code ${code.code}`}</p>
      <p className="text-xs text-ink2">
        Code {code.code} · {codeState(code).toLowerCase()} · used {code.uses}
        {code.max_uses === null ? "" : ` of ${code.max_uses}`}
      </p>
      {code.is_active ? <ShareButtons code={code} /> : null}
    </div>
  );
}
