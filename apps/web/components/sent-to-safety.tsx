import { safetyOutcome, type SentToSafety } from "@/lib/admin/sent-to-safety";
import { categoryWords } from "@/lib/admin/safety";
import { formatDate } from "@/lib/format";
import { createClient } from "@/lib/supabase/server";

/** For reviewers: what was sent to safety, open or closed in the last 30 days. */
export async function getSentToSafety(): Promise<SentToSafety[]> {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_sent_to_safety");
  if (error) throw new Error(`admin_sent_to_safety failed: ${error.code}`);
  return data as unknown as SentToSafety[];
}

export function SentToSafetyList({ items }: { items: SentToSafety[] }) {
  if (items.length === 0) return null;
  return (
    <section aria-labelledby="sent-to-safety" className="max-w-2xl space-y-2">
      <h2 id="sent-to-safety" className="border-b border-ink pb-1 font-serif text-[28px] leading-tight">
        Sent to safety
      </h2>
      <ul>
        {items.map((item) => (
          <li key={item.report_id} className="border-b border-hairline py-2 text-sm">
            <p className="font-medium break-words">
              {item.user_id ? item.first_name || "Unnamed" : "An account since erased"} ·{" "}
              {categoryWords(item.category)}
            </p>
            <p>
              {safetyOutcome(item)}
              {item.decided_at ? ` on ${formatDate(item.decided_at)}` : ""}
              {item.decided_by ? ` (${item.decided_by})` : ""}
            </p>
            <p className="text-xs text-ink2">
              Sent {formatDate(item.sent_at)} by {item.mine ? "you" : (item.sent_by ?? "a former colleague")}
            </p>
          </li>
        ))}
      </ul>
    </section>
  );
}
