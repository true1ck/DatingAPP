import { hmacHex } from "../_shared/crypto.ts";
import { serviceClient } from "../_shared/db.ts";
import { requireEnv } from "../_shared/env.ts";
import { smsSender } from "../_shared/sms.ts";
import { handleSendSms } from "./handler.ts";

const db = serviceClient();
const sender = smsSender();

async function sendOtp(phone: string, otp: string): Promise<void> {
  if (!sender) throw new Error("no SMS vendor is configured");
  await sender.code(phone, otp);
}

Deno.serve((req) =>
  handleSendSms(req, {
    hookSecret: requireEnv("SEND_SMS_HOOK_SECRET"),
    async isPhoneBlocked(phone) {
      const hash = await hmacHex(requireEnv("PHONE_HASH_SECRET"), phone);
      const { data, error } = await db.from("blocked_phones").select("phone_hash")
        .eq("phone_hash", hash).gt("expires_at", new Date().toISOString()).maybeSingle();
      if (error) throw new Error(error.message);
      return data !== null;
    },
    async consumeOtpQuota(userId) {
      const { data, error } = await db.rpc("consume_rate_limit", {
        p_user_id: userId,
        p_bucket: "otp",
        p_limit: 5,
        p_window_seconds: 3600,
      });
      if (error) throw new Error(error.message);
      return data === true;
    },
    async reserve(ipAddress, userId) {
      const { data, error } = await db.rpc("sms_reserve", {
        p_provider: sender?.name ?? "none",
        p_user_id: userId,
        // Kept two days, hashed, to hold one address to its hourly limit.
        p_ip_hash: ipAddress
          ? await hmacHex(requireEnv("PHONE_HASH_SECRET"), `ip:${ipAddress}`)
          : null,
      });
      if (error) throw new Error(error.message);
      return data;
    },
    async report(id, ok) {
      const { error } = await db.rpc("sms_result", { p_id: id, p_ok: ok });
      if (error) throw new Error(error.message);
    },
    sendOtp,
  })
);
