/**
 * A member's photo from a short-lived signed link. Not next/image: its
 * server-side cache would keep private photos.
 */
export function PrivatePhoto({ src, alt, className }: { src?: string; alt: string; className?: string }) {
  return (
    // eslint-disable-next-line @next/next/no-img-element
    <img
      src={src}
      alt={alt}
      referrerPolicy="no-referrer"
      className={`aspect-4/5 w-full rounded-thumb bg-soft object-cover ${className ?? ""}`}
    />
  );
}
