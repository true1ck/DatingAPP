export function Wordmark({ suffix }: { suffix?: string }) {
  return (
    <span className="font-serif text-[30px] leading-none italic">
      mila
      {suffix ? <span className="ml-1.5 font-sans text-base not-italic">{suffix}</span> : null}
    </span>
  );
}
