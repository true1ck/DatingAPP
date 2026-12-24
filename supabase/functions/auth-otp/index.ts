// The clients call /auth/v1/otp as usual; the proxy in front rewrites it to
// /functions/v1/auth-otp (deploy/). Locally it can be called by name.
import { addressKey, numberKey } from "../_shared/code_requests.ts";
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

const deps: OtpDeps = {
  // SUPABASE_URL is the gateway inside the network, which doesn't rewrite.
  authUrl: `${requireEnv("SUPABASE_URL")}/auth/v1/otp`,
  // The counter behind the lock on wrong codes, under keys of its own.
  attempt: (key, limit, windowSeconds) =>
    rpc("auth_attempt", { p_key: key, p_limit: limit, p_window_seconds: windowSeconds }),
  giveBack: (key) => rpc("auth_attempt_settle", { p_key: key, p_outcome: "unknown" }),
  countSilent: async (phone, ip) => {
    await rpc("sms_reserve", {
      p_provider: "none",
      p_number_hash: await numberKey(phone),
      p_ip_hash: ip ? await addressKey(ip) : null,
      p_silent: true,
    });
  },
  hash: (value) => hmacHex(requireEnv("PHONE_HASH_SECRET"), `otp:${value}`),
  fetch,
  later: (work) => EdgeRuntime.waitUntil(work),
  wait: (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
};

Deno.serve((req) => handleOtp(req, deps));
