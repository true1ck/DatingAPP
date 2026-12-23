import type { ReactNode } from "react";
import { fontVariables } from "@/app/fonts";

/** The partner and admin tools use the light theme only. */
export function ToolDocument({ children }: { children: ReactNode }) {
  return (
    <html lang="en" data-theme="light" className={fontVariables}>
      <body>{children}</body>
    </html>
  );
}
