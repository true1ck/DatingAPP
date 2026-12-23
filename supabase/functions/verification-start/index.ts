// POST /functions/v1/verification-start -> {provider, session_token, sdk_config}
import { fromPostgres, requireUser, serviceClient } from "../_shared/db.ts";
import { endpoint, json } from "../_shared/http.ts";
import { withIdempotency } from "../_shared/idempotency.ts";
import { providerFromEnv } from "../_shared/verification.ts";

const db = serviceClient();

Deno.serve(endpoint(async (req) => {
  const userId = await requireUser(req, db);
  return json(
    await withIdempotency(db, req, userId, "verification-start", async () => {
      const provider = providerFromEnv();
      const ref = `${provider.name}_${crypto.randomUUID()}`;
      // Checks the state, consent, admission and the 3-a-day limit.
      const { error } = await db.rpc("start_verification", {
        p_user_id: userId,
        p_provider: provider.name,
        p_provider_ref: ref,
      });
      if (error) throw fromPostgres(error);
      const session = await provider.createSession(ref);
      return {
        provider: provider.name,
        session_token: session.sessionToken,
        sdk_config: session.sdkConfig,
      };
    }),
  );
}));
