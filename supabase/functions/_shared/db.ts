import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import { requireEnv } from "./env.ts";
import { AppError } from "./http.ts";

/** Service-role client. Bypasses RLS: every caller must check permissions itself. */
export function serviceClient(): SupabaseClient {
  return createClient(requireEnv("SUPABASE_URL"), requireEnv("SUPABASE_SERVICE_ROLE_KEY"), {
    auth: { persistSession: false, autoRefreshToken: false },
  });
}

/** The signed-in user behind a request, verified by Auth. */
export async function requireUser(req: Request, db: SupabaseClient): Promise<string> {
  const token = req.headers.get("authorization")?.replace(/^Bearer\s+/i, "");
  if (token) {
    const { data } = await db.auth.getUser(token);
    if (data.user) return data.user.id;
  }
  throw new AppError("not_signed_in", "Sign in again.", 401);
}

/** Turns a P0001 raised by our SQL functions into the API error shape. */
export function fromPostgres(
  error: { code?: string; message: string; details?: string | null },
): Error {
  if (error.code === "P0001") {
    return new AppError(error.message, error.details ?? "That didn't work.");
  }
  return new Error(`database: ${error.message}`);
}

/**
 * A staff member with one of these roles. Asked as the caller, so the database
 * applies the same rules as for its own staff functions, the second factor
 * included.
 */
export async function requireStaff(
  req: Request,
  db: SupabaseClient,
  roles: ("owner" | "reviewer" | "safety" | "support" | "analyst")[],
): Promise<string> {
  const userId = await requireUser(req, db);
  const asCaller = createClient(requireEnv("SUPABASE_URL"), requireEnv("SUPABASE_ANON_KEY"), {
    global: { headers: { authorization: req.headers.get("authorization")! } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data, error } = await asCaller.rpc("is_staff", { roles });
  if (error) throw new Error(`database: ${error.message}`);
  if (data !== true) throw new AppError("not_allowed", "Your role can't do this.", 403);
  return userId;
}
