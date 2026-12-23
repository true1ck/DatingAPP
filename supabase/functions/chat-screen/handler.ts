// The optional second opinion on chat messages. The rules in the database work
// without it; this only adds things for a person to look at.
import { json } from "../_shared/http.ts";

export type Verdict = "ok" | "harassment" | "scam" | "unclear";

export interface ScreenItem {
  message_id: string;
  /** Oldest first; "A" wrote the message being judged, which is the last one. */
  transcript: { from: "A" | "B"; text: string }[];
}

export interface ScreenDeps {
  claim(limit: number): Promise<ScreenItem[]>;
  record(messageId: string, verdict: Verdict): Promise<void>;
  /** Left out when no model is configured. */
  classify?: (transcript: ScreenItem["transcript"]) => Promise<Verdict>;
}

export async function handleScreen(deps: ScreenDeps): Promise<Response> {
  // Without a model nothing is claimed, so nothing is marked as checked.
  if (!deps.classify) return json({ skipped: "not_configured" });
  const items = await deps.claim(10);
  const totals = { claimed: items.length, ok: 0, flagged: 0, failed: 0 };
  for (const item of items) {
    try {
      const verdict = await deps.classify(item.transcript);
      await deps.record(item.message_id, verdict);
      totals[verdict === "ok" ? "ok" : "flagged"] += 1;
    } catch (error) {
      // The claim runs out and it is tried again, a few times at most.
      console.error("chat_screen_failed", error instanceof Error ? error.message : "");
      totals.failed += 1;
    }
  }
  return json(totals);
}
