import { addressKey, numberKey } from "../_shared/code_requests.ts";
import { hmacHex } from "../_shared/crypto.ts";
import { serviceClient } from "../_shared/db.ts";
import { requireEnv } from "../_shared/env.ts";
import { smsSender } from "../_shared/sms.ts";
import { handleSendSms } from "./handler.ts";

declare const EdgeRuntime: { waitUntil(work: Promise<unknown>): void };

const db = serviceClient();
const sender = smsSender();

async function sendOtp(phone: string, otp: string): Promise<void> {
  if (!sender) throw new Error("no SMS vendor is configured");
  await sender.code(phone, otp);
}

Deno.serve((req) =>
  handleSendSms(req, {
    hookSecret: requireEnv("SEND_SMS_HOOK_SECRET"),
    canSend: sender !== null,
    async isPhoneBlocked(phone) {
      const hash = await hmacHex(requireEnv("PHONE_HASH_SECRET"), phone);
      const { data, error } = await db.from("blocked_phones").select("phone_hash")
        .eq("phone_hash", hash).gt("expires_at", new Date().toISOString()).maybeSingle();
      if (error) throw new Error(error.message);
      return data !== null;
    },
    async reserve({ phone, userId, ipAddress, blocked }) {
      const { data, error } = await db.rpc("sms_reserve", {
        p_provider: sender?.name ?? "none",
        p_user_id: userId,
        p_number_hash: await numberKey(phone),
        p_ip_hash: ipAddress ? await addressKey(ipAddress) : null,
        p_silent: blocked,
      });
      if (error) throw new Error(error.message);
      return data;
    },
    async report(id, ok) {
      const { error } = await db.rpc("sms_result", { p_id: id, p_ok: ok });
      if (error) throw new Error(error.message);
    },
    sendOtp,
    later: (work) => EdgeRuntime.waitUntil(work),
  })
);
