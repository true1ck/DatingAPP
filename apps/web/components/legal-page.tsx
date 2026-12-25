import { withDataHandling, withNames, withNoticeDate } from "@/lib/data-handling";
import { datePassOf, withDatePass } from "@/lib/date-pass";
import { fillBlanks } from "@/lib/legal";
import { legalValues } from "@/lib/legal-values";
import { getPublicConfig } from "@/lib/rpc/public";
import { Markdown } from "./markdown";

/** A published text, marked as a draft until the owner says it is approved. */
export async function LegalPage({ sources }: { sources: string[] }) {
  const config = await getPublicConfig();
  const pass = datePassOf(config);
  const handling = config?.data_handling ?? null;
  const values = withNames(legalValues, handling);
  const notice = config?.notice_changed_on
    ? { version: config.consent_notice_version, changedOn: config.notice_changed_on }
    : null;
  return (
    <article className="max-w-2xl">
      {legalValues.LEGAL_APPROVED === "yes" ? null : (
        <p role="note" className="mb-6 border-y border-t-accent border-b-hairline py-3 text-sm text-accent-text">
          Draft. This text is waiting for legal approval.
        </p>
      )}
      {sources.map((source) => (
        <Markdown
          key={source.slice(0, 80)}
          source={withNoticeDate(
            withDataHandling(withDatePass(fillBlanks(source, values), pass), handling),
            notice,
          )}
        />
      ))}
    </article>
  );
}
