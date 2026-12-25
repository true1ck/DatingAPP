// POST /functions/v1/verification-start {document?: "aadhaar" | "driving_licence"}
//   -> {provider, session_token, sdk_config}
import { cashfreeFromEnv, type IdDocument } from "../_shared/cashfree.ts";
import { fromPostgres, requireUser, serviceClient } from "../_shared/db.ts";
import { AppError, endpoint, json } from "../_shared/http.ts";
import { withIdempotency } from "../_shared/idempotency.ts";
import { processEnv } from "../_shared/stage.ts";
import { type Started, startVerification } from "./handler.ts";

const db = serviceClient();

Deno.serve(endpoint(async (req) => {
  const userId = await requireUser(req, db);
  const document = (await req.json().catch(() => null))?.document;
  if (document !== undefined && document !== "aadhaar" && document !== "driving_licence") {
    throw new AppError("invalid_request", "Choose Aadhaar or driving licence.");
  }
  return json(
    await withIdempotency(db, req, userId, "verification-start", () =>
      startVerification({
        env: processEnv,
        document: document as IdDocument | undefined,
        async config() {
          const { data, error } = await db.from("app_config").select("key,value")
            .in("key", ["verification_mode", "verification_call_window", "site_url"]);
          if (error) throw fromPostgres(error);
          return Object.fromEntries(data.map((row) => [row.key, row.value]));
        },
        async start(provider, ref) {
          // Checks the state, consent, admission and the 3-a-day limit.
          const { data, error } = await db.rpc("start_verification", {
            p_user_id: userId,
            p_provider: provider,
            p_provider_ref: ref,
          });
          if (error) throw fromPostgres(error);
          return data as Started;
        },
        async saveState(ref, state) {
          const { error } = await db.rpc("verification_step", { p_ref: ref, p_state: state });
          if (error) throw fromPostgres(error);
        },
        cashfree: () => cashfreeFromEnv(),
        now: Date.now,
        newId: () => crypto.randomUUID(),
      })),
  );
}));
