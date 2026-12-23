// POST /functions/v1/export-my-data {}
// Asks for a copy of the member's data. export-build writes it.
import { AppError } from "../_shared/http.ts";

export interface RequestDeps {
  request(userId: string, baseUrl: string | null): Promise<unknown>;
}

const STATUS: Record<string, number> = {
  not_found: 404,
  account_closed: 403,
  request_pending: 409,
  rate_limited: 429,
};

export async function requestExport(
  userId: string,
  baseUrl: string | null,
  deps: RequestDeps,
): Promise<unknown> {
  try {
    return await deps.request(userId, baseUrl);
  } catch (error) {
    if (error instanceof AppError && STATUS[error.code]) {
      throw new AppError(error.code, error.message, STATUS[error.code]);
    }
    throw error;
  }
}
