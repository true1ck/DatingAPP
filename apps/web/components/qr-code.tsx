import { qrModules, qrPath, QUIET } from "@/lib/partner/qr";

/** A link drawn as a QR code, for scanning from a screen or a printed sheet. */
export function QrCode({
  url,
  label,
  className,
}: {
  url: string;
  label: string;
  className: string;
}) {
  const modules = qrModules(url);
  const side = modules.length + 2 * QUIET;
  return (
    <svg
      viewBox={`0 0 ${side} ${side}`}
      role="img"
      aria-label={label}
      shapeRendering="crispEdges"
      className={`${className} bg-paper fill-ink`}
    >
      <path d={qrPath(modules)} />
    </svg>
  );
}
