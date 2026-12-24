// The app calls /auth/v1/verify as usual; the proxy in front rewrites it to
// /functions/v1/auth-verify (deploy/). Locally it can be called by name.
import { hmacHex } from "../_shared/crypto.ts";
import { serviceClient } from "../_shared/db.ts";
import { requireEnv } from "../_shared/env.ts";
import { handleVerify, type VerifyDeps } from "./handler.ts";

const db = serviceClient();

async function rpc<T>(name: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await db.rpc(name, args);
  if (error) throw new Error(`database: ${error.message}`);
  return data as T;
}

const deps: VerifyDeps = {
  // SUPABASE_URL is the gateway inside the network, which doesn't rewrite.
  authUrl: `${requireEnv("SUPABASE_URL")}/auth/v1/verify`,
  attempt: (key, limit, windowSeconds) =>
    rpc("auth_attempt", { p_key: key, p_limit: limit, p_window_seconds: windowSeconds }),
  settle: (key, outcome) => rpc("auth_attempt_settle", { p_key: key, p_outcome: outcome }),
  emailLinkAllowed: (hash) => rpc("email_link_allowed", { p_token_hash: hash }),
  codeMatches: (phone, code) => rpc("sign_in_code_matches", { p_phone: phone, p_code: code }),
  hash: (value) => hmacHex(requireEnv("PHONE_HASH_SECRET"), `verify:${value}`),
  fetch,
};

Deno.serve((req) => handleVerify(req, deps));
