import type { ReactNode } from "react";

export function Notice({ children }: { children: ReactNode }) {
  return (
    <p role="status" className="border-y border-t-ink border-b-hairline py-3 text-sm">
      {children}
    </p>
  );
}

export function ErrorNotice({ children }: { children: ReactNode }) {
  return (
    <p role="alert" className="border-y border-t-danger border-b-hairline py-3 text-sm text-danger">
      {children}
    </p>
  );
}

export function Empty({ children }: { children: ReactNode }) {
  return <p className="border-y border-hairline py-10 text-center text-ink2">{children}</p>;
}
