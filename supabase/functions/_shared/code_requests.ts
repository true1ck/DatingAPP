// What auth-send-sms and auth-otp must count alike (sms_reserve): a number and a
// network address, each as a keyed hash.
import { hmacHex } from "./crypto.ts";
import { requireEnv } from "./env.ts";

export const numberKey = (phoneE164: string) =>
  hmacHex(requireEnv("PHONE_HASH_SECRET"), `sms:${phoneE164}`);

export const addressKey = (ip: string) =>
  hmacHex(requireEnv("PHONE_HASH_SECRET"), `ip:${addressBlock(ip)}`);

/**
 * What one line holds: an IPv4 address, or the /64 an IPv6 one is given, any
 * address of which it can use.
 */
export function addressBlock(ip: string): string {
  if (!ip.includes(":")) return ip;
  let host: string;
  try {
    // Writes any IPv6 address one way, in hex throughout.
    host = new URL(`http://[${ip.split("%")[0]}]/`).hostname.slice(1, -1);
  } catch {
    return ip;
  }
  const [head, tail = ""] = host.split("::");
  const left = head ? head.split(":") : [];
  const right = tail ? tail.split(":") : [];
  const groups = [...left, ...Array(8 - left.length - right.length).fill("0"), ...right];
  // An IPv4 address written as an IPv6 one is that address.
  if (groups.slice(0, 6).join(":") === "0:0:0:0:0:ffff") {
    return groups.slice(6).flatMap((group) => {
      const value = parseInt(group, 16);
      return [value >> 8, value & 255];
    }).join(".");
  }
  return `${groups.slice(0, 4).join(":")}::/64`;
}

/** Only these are texted: the launch cities are in India. */
export const INDIAN_MOBILE = /^\+91[6-9]\d{9}$/;
