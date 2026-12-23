import { fillBlanks } from "@/lib/legal";
import { legalValues } from "@/lib/legal-values";
import { Markdown } from "./markdown";

/** A published text, marked as a draft until the owner says it is approved. */
export function LegalPage({ sources }: { sources: string[] }) {
  return (
    <article className="max-w-2xl">
      {legalValues.LEGAL_APPROVED === "yes" ? null : (
        <p role="note" className="mb-6 border-y border-t-accent border-b-hairline py-3 text-sm text-accent-text">
          Draft. This text is waiting for legal approval.
        </p>
      )}
      {sources.map((source) => (
        <Markdown key={source.slice(0, 80)} source={fillBlanks(source, legalValues)} />
      ))}
    </article>
  );
}
