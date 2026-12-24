// The clients sign links as usual; the proxy in front rewrites the request to
// /functions/v1/storage-sign (deploy/).
import { requireEnv } from "../_shared/env.ts";
import { handleSign, type SignDeps } from "./handler.ts";

const deps: SignDeps = {
  // SUPABASE_URL is the gateway inside the network, which doesn't rewrite.
  signUrl: `${requireEnv("SUPABASE_URL")}/storage/v1/object/sign`,
  fetch,
};

Deno.serve((req) => handleSign(req, deps));
