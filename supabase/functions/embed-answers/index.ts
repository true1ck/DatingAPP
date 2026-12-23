// Called by pg_cron while written answers are waiting for an embedding.
import { requireCron } from "../_shared/cron.ts";
import { fromPostgres, serviceClient } from "../_shared/db.ts";
import { endpoint, json } from "../_shared/http.ts";
import { embed } from "../_shared/openai.ts";

const db = serviceClient();

Deno.serve(endpoint(async (req) => {
  await requireCron(req, "embed-answers");
  const apiKey = Deno.env.get("OPENAI_API_KEY");
  if (!apiKey) return json({ skipped: "not_configured" });

  const pending = await db.rpc("pending_embeddings", { p_limit: 50 });
  if (pending.error) throw fromPostgres(pending.error);
  const rows: { user_id: string; question_id: string; written: string; updated_at: string }[] =
    pending.data ?? [];
  if (rows.length === 0) return json({ embedded: 0 });

  const vectors = await embed(apiKey, rows.map((r) => r.written));
  let embedded = 0;
  for (const [i, row] of rows.entries()) {
    const saved = await db.rpc("save_embedding", {
      p_user_id: row.user_id,
      p_question_id: row.question_id,
      p_updated_at: row.updated_at,
      p_embedding: JSON.stringify(vectors[i]),
    });
    if (saved.error) throw fromPostgres(saved.error);
    if (saved.data) embedded += 1;
  }
  return json({ embedded });
}));
