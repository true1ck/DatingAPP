import { cache } from "react";
import type { SharedDate } from "@/lib/share";
import { createAnonymousClient } from "@/lib/supabase/anonymous";

/**
 * `ended` when the link gives nothing (expired, turned off, cancelled, unknown);
 * `unavailable` when we couldn't ask, which must never read as ended.
 */
export type SharedDateResult =
  | { status: "live"; date: SharedDate }
  | { status: "ended" }
  | { status: "unavailable" };

export const getSharedDate = cache(async (token: string): Promise<SharedDateResult> => {
  try {
    const { data, error } = await createAnonymousClient().rpc("get_shared_date", { token });
    if (error) {
      // The token is a secret: log nothing but the database's code.
      console.error("get_shared_date failed", { code: error.code });
      return { status: "unavailable" };
    }
    return data
      ? { status: "live", date: data as unknown as SharedDate }
      : { status: "ended" };
  } catch {
    console.error("get_shared_date failed", { code: "network" });
    return { status: "unavailable" };
  }
});
