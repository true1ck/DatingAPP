// The clients call /auth/v1/otp as usual; the proxy in front rewrites it to
// /functions/v1/auth-otp (deploy/). Locally it can be called by name.
import { hmacHex } from "../_shared/crypto.ts";
import { serviceClient } from "../_shared/db.ts";
import { requireEnv } from "../_shared/env.ts";
import { handleOtp, type OtpDeps } from "./handler.ts";

declare const EdgeRuntime: { waitUntil(work: Promise<unknown>): void };

const db = serviceClient();

async function rpc<T>(name: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await db.rpc(name, args);
  if (error) throw new Error(`database: ${error.message}`);
  return data as T;
}

// The counter behind the lock on wrong codes, under keys of its own. Its window
// of 60 seconds counts the current and the previous minute.
const attempt = (key: string, limit: number) =>
  rpc<boolean>("auth_attempt", { p_key: key, p_limit: limit, p_window_seconds: 60 });

const deps: OtpDeps = {
  // SUPABASE_URL is the gateway inside the network, which doesn't rewrite.
  authUrl: `${requireEnv("SUPABASE_URL")}/auth/v1/otp`,
  mark: async (key) => {
    await attempt(key, 1_000_000);
  },
  marked: async (key) => {
    // A limit of one refuses a marked number. Otherwise the try is given back.
    if (!(await attempt(key, 1))) return true;
    await rpc("auth_attempt_settle", { p_key: key, p_outcome: "unknown" });
    return false;
  },
  hash: (value) => hmacHex(requireEnv("PHONE_HASH_SECRET"), `otp:${value}`),
  fetch,
  later: (work) => EdgeRuntime.waitUntil(work),
};

Deno.serve((req) => handleOtp(req, deps));
