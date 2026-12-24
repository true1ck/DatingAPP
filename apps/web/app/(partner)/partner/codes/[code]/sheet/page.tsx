import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { textLink } from "@/components/button";
import { PrintButton } from "@/components/print-button";
import { QrCode } from "@/components/qr-code";
import { requirePartner } from "@/lib/auth";
import { normalizeCode, WHAT_MILA_IS } from "@/lib/codes";
import { eventWhen } from "@/lib/events";
import { getCodes, getDashboard, getEvents } from "@/lib/partner/data";

export const metadata: Metadata = { title: "Sheet to print" };

/** One page to put on a counter or a wall: the QR, the code and what it is. */
export default async function SheetPage({ params }: PageProps<"/partner/codes/[code]/sheet">) {
  await requirePartner();
  const wanted = normalizeCode((await params).code);
  const [codes, board, events] = await Promise.all([getCodes(), getDashboard(), getEvents()]);
  const code = codes.find((c) => c.code === wanted);
  // A code that lets nobody in is not one to put up.
  if (!code?.url || !code.is_active) notFound();
  const event = events.find((e) => e.event_id === code.event_id);
  return (
    <div className="mx-auto max-w-md space-y-5 text-center">
      <h1 className="font-serif text-[40px] leading-none break-words">
        {event ? event.title : `Join Mila through ${board.partner.name}`}
      </h1>
      {event ? (
        <p>
          {board.partner.name} · {eventWhen(event.starts_at, event.ends_at)}
        </p>
      ) : null}
      <p>{WHAT_MILA_IS}</p>
      <QrCode url={code.url} label={`QR code for ${code.code}`} className="mx-auto w-full max-w-72" />
      <p>Scan it, or enter this code when you sign up</p>
      <p className="font-serif text-[52px] leading-none tracking-wide break-all">{code.code}</p>
      <p className="text-sm break-all">{code.url}</p>
      <div className="flex flex-wrap items-center justify-center gap-3 print:hidden">
        <PrintButton label="Print this sheet" />
        <Link href="/partner/codes" className={textLink}>
          All codes
        </Link>
      </div>
    </div>
  );
}
