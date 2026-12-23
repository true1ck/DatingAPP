import { safeEqual } from "./crypto.ts";
import { requireEnv } from "./env.ts";
import { AppError } from "./http.ts";

/** For functions only pg_cron calls (public.invoke_edge_function). */
export function requireCron(req: Request): void {
  if (!safeEqual(req.headers.get("x-cron-secret") ?? "", requireEnv("CRON_SECRET"))) {
    throw new AppError("not_allowed", "Not allowed.", 401);
  }
}
