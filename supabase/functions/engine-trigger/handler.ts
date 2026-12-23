// Passes a matching request on to the engine. The engine is never reachable
// with anything but the shared secret, and only this function holds it.
import { AppError, json, readJson } from "../_shared/http.ts";

export interface TriggerDeps {
  /** True for the schedule's signature or the cron secret. */
  isCron(req: Request): boolean | Promise<boolean>;
  /** Throws unless the caller is signed in as an owner or reviewer. */
  requireReviewer(req: Request): Promise<void>;
  /** The city is open for matching work. */
  cityExists(code: string): Promise<boolean>;
  engine?: { url: string; secret: string };
  fetch(url: string, init: RequestInit): Promise<Response>;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const CITY = /^[a-z]{2,8}$/;

function invalid(): never {
  throw new AppError("invalid_request", "That request couldn't be read.");
}

export interface EngineRequest {
  path: "/runs" | "/notes";
  body: {
    city_code?: string;
    kind?: string;
    event_id?: string;
    intro_ids?: string[];
    test?: true;
  };
}

/** The engine path and body for a request. */
export function engineRequest(input: Record<string, unknown>): EngineRequest {
  const { kind, city_code, event_id, intro_ids, test } = input;
  // A run over test members only, started by hand.
  if (test !== undefined && test !== false && !(test === true && kind === "manual")) {
    return invalid();
  }
  if (kind === "notes") {
    const valid = Array.isArray(intro_ids) && intro_ids.length > 0 && intro_ids.length <= 100 &&
      intro_ids.every((id) => typeof id === "string" && UUID.test(id));
    return valid ? { path: "/notes", body: { intro_ids: intro_ids as string[] } } : invalid();
  }
  if (kind !== "weekly" && kind !== "manual" && kind !== "event") return invalid();
  if (typeof city_code !== "string" || !CITY.test(city_code)) return invalid();
  if (kind === "event") {
    if (typeof event_id !== "string" || !UUID.test(event_id)) return invalid();
    return { path: "/runs", body: { city_code, kind, event_id } };
  }
  return { path: "/runs", body: test ? { city_code, kind, test } : { city_code, kind } };
}

export async function handleTrigger(req: Request, deps: TriggerDeps): Promise<Response> {
  if (!(await deps.isCron(req))) await deps.requireReviewer(req);
  const { path, body } = engineRequest(await readJson(req));
  if (body.city_code && !(await deps.cityExists(body.city_code))) invalid();
  if (!deps.engine) {
    throw new AppError("engine_not_configured", "The matching engine isn't set up here.", 503);
  }

  const unreachable = () =>
    new AppError("engine_unavailable", "The matching engine didn't answer. Try again.", 502, true);
  let response: Response;
  try {
    response = await deps.fetch(`${deps.engine.url.replace(/\/+$/, "")}${path}`, {
      method: "POST",
      headers: { "content-type": "application/json", "x-engine-secret": deps.engine.secret },
      body: JSON.stringify(body),
      // Runs are answered at once; new notes take a few seconds each.
      signal: AbortSignal.timeout(60_000),
    });
  } catch {
    throw unreachable();
  }
  if (!response.ok) {
    console.error("engine answered", response.status);
    await response.body?.cancel();
    throw unreachable();
  }
  return json(await response.json(), response.status);
}
