// What auth-send-sms and auth-otp must count alike (sms_reserve): a number and a
// network address, each as a keyed hash.
import { hmacHex } from "./crypto.ts";
import { requireEnv } from "./env.ts";

export const numberKey = (phoneE164: string) =>
  hmacHex(requireEnv("PHONE_HASH_SECRET"), `sms:${phoneE164}`);

export const addressKey = (ip: string) => hmacHex(requireEnv("PHONE_HASH_SECRET"), `ip:${ip}`);

/** Only these are texted: the launch cities are in India. */
export const INDIAN_MOBILE = /^\+91[6-9]\d{9}$/;
