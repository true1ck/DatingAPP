import { hmacHex } from "../_shared/crypto.ts";
import { serviceClient } from "../_shared/db.ts";
import { requireEnv } from "../_shared/env.ts";
import { sendOtpViaMsg91 } from "../_shared/msg91.ts";
import { handleSendSms } from "./handler.ts";

const db = serviceClient();

async function sendOtp(phone: string, otp: string): Promise<void> {
  if (Deno.env.get("SMS_DRY_RUN") === "true") {
    console.log(`[dry run] code for ${phone}: ${otp}`);
    return;
  }
  await sendOtpViaMsg91(
    {
      authKey: requireEnv("MSG91_AUTH_KEY"),
      templateId: requireEnv("MSG91_OTP_TEMPLATE_ID"),
      otpVar: Deno.env.get("MSG91_OTP_VAR") || "otp",
    },
    phone,
    otp,
  );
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
    sendOtp,
  })
);
