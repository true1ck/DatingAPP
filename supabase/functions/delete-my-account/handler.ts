// POST /functions/v1/delete-my-account {confirm: "DELETE", even_with_date?}
// Closes the account now; hard-delete erases it 30 days later.
import { AppError } from "../_shared/http.ts";

export interface DeleteDeps {
  remove(userId: string, evenWithDate: boolean): Promise<{ hard_delete_on: string }>;
  /** Ends every session the member has. */
  signOutEverywhere(): Promise<void>;
}

const STATUS: Record<string, number> = {
  not_found: 404,
  account_closed: 403,
  not_allowed: 403,
  active_date_soon: 409,
};

export async function deleteAccount(
  userId: string,
  body: Record<string, unknown>,
  deps: DeleteDeps,
): Promise<{ hard_delete_on: string }> {
  if (body.confirm !== "DELETE") {
    throw new AppError("invalid_request", "Type DELETE to confirm.");
  }
  let result: { hard_delete_on: string };
  try {
    result = await deps.remove(userId, body.even_with_date === true);
  } catch (error) {
    if (error instanceof AppError && STATUS[error.code]) {
      throw new AppError(error.code, error.message, STATUS[error.code]);
    }
    throw error;
  }
  try {
    await deps.signOutEverywhere();
  } catch (error) {
    // The account is closed either way: every member call now refuses.
    console.error("sign_out_failed", error instanceof Error ? error.message : "unknown");
  }
  return result;
}
