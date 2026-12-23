import type { ReactNode } from "react";

/** A large serif title under a one-line context, with the page's actions. */
export function PageHead({
  context,
  title,
  actions,
}: {
  context?: ReactNode;
  title: ReactNode;
  actions?: ReactNode;
}) {
  return (
    <header className="flex flex-wrap items-end justify-between gap-x-6 gap-y-3">
      <div>
        {context ? <p className="text-xs text-ink2">{context}</p> : null}
        <h1 className="mt-1 font-serif text-[36px] leading-none wide:text-[46px]">{title}</h1>
      </div>
      {actions ? <div className="flex flex-wrap gap-2">{actions}</div> : null}
    </header>
  );
}
