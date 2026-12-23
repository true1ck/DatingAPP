// Who may call the functions that run on a schedule.
//
// The database signs each call (public.invoke_edge_function), because its
// request queue is readable by any database login and must never hold the
// secret. An operator who has the secret may send it as x-cron-secret.

import { hmacHex, safeEqual } from "./crypto.ts";
import { requireEnv } from "./env.ts";
import { AppError } from "./http.ts";

/** How old or new a signature's time may be, in seconds. */
const WINDOW = 300;

/** `name` is the function being called: a signature for one is no use for another. */
export async function isCronCall(
  req: Request,
  name: string,
  secret: string | undefined,
  now = Date.now(),
): Promise<boolean> {
  if (!secret) return false;
  const plain = req.headers.get("x-cron-secret");
  if (plain !== null) return safeEqual(plain, secret);

  const [at, signature, rest] = (req.headers.get("x-cron-signature") ?? "").split(".");
  if (!signature || rest !== undefined || !/^\d{1,12}$/.test(at)) return false;
  if (Math.abs(now / 1000 - Number(at)) > WINDOW) return false;
  // A clone, so the function can still read the body.
  const body = await req.clone().text();
  return safeEqual(signature, await hmacHex(secret, `${at}.${name}.${body}`));
}

/** For functions only the schedule or an operator calls. */
export async function requireCron(req: Request, name: string): Promise<void> {
  if (!(await isCronCall(req, name, requireEnv("CRON_SECRET")))) {
    throw new AppError("not_allowed", "Not allowed.", 401);
  }
}
