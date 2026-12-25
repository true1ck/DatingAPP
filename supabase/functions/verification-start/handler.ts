// Opens a check with whichever provider is switched on:
//   manual    a selfie, then a staff member's video call
//   cashfree  a selfie, then the Aadhaar or licence record through DigiLocker
//   sandbox   outside production only
import type { CashfreeClient, IdDocument } from "../_shared/cashfree.ts";
import { AppError } from "../_shared/http.ts";
import { type Env } from "../_shared/stage.ts";
import {
  chosenProvider,
  sandboxFromEnv,
  unavailable,
  type VerificationProvider,
} from "../_shared/verification.ts";

export interface Started {
  ref: string;
  step: string;
  provider_state: { digilocker_url?: string; linked_at?: string; document?: IdDocument };
}

export interface StartDeps {
  env: Env;
  /** What the member chose to share through DigiLocker. */
  document?: IdDocument;
  /** app_config: verification_mode, verification_call_window, site_url. */
  config(): Promise<Record<string, unknown>>;
  /** start_verification, which checks who may start and how often. */
  start(provider: string, ref: string): Promise<Started>;
  saveState(ref: string, state: Record<string, string>): Promise<void>;
  cashfree(): CashfreeClient | null;
  sandbox?: () => VerificationProvider;
  now(): number;
  newId(): string;
}

/** A DigiLocker link stops working after about ten minutes. */
const LINK_LIFE_MS = 9 * 60 * 1000;

export async function startVerification(deps: StartDeps): Promise<Record<string, unknown>> {
  const config = await deps.config();
  const name = chosenProvider(config.verification_mode, deps.env);
  const answer = (sdkConfig: Record<string, unknown>, token: string = deps.newId()) => ({
    provider: name,
    session_token: token,
    sdk_config: sdkConfig,
  });

  if (name === "manual") {
    const { ref } = await deps.start(name, deps.newId());
    return answer({
      ref,
      steps: ["selfie", "call"],
      call_window: config.verification_call_window ?? null,
    });
  }

  if (name === "cashfree") {
    const client = deps.cashfree();
    const site = typeof config.site_url === "string" ? config.site_url.replace(/\/+$/, "") : "";
    if (!client || !site) {
      console.error("cashfree_not_usable", client ? "site_url is empty" : "no keys");
      throw unavailable();
    }
    const returnUrl = `${site}/verified`;
    const { ref, step, provider_state } = await deps.start(name, deps.newId());
    const document = deps.document ?? "aadhaar";
    let url = provider_state.digilocker_url;
    const stale = !url || !provider_state.linked_at ||
      (provider_state.document ?? "aadhaar") !== document ||
      deps.now() - Date.parse(provider_state.linked_at) > LINK_LIFE_MS;
    if (stale && (step === "selfie" || step === "digilocker")) {
      const linkId = deps.newId();
      try {
        url = await client.createLink(linkId, returnUrl, document);
      } catch (error) {
        console.error("cashfree_link_failed", error instanceof Error ? error.message : "");
        throw unavailable();
      }
      await deps.saveState(ref, {
        digilocker_url: url,
        link_id: linkId,
        linked_at: new Date(deps.now()).toISOString(),
        document,
      });
    }
    return answer({
      ref,
      steps: ["selfie", "digilocker"],
      digilocker_url: url ?? null,
      return_url: returnUrl,
      document,
    });
  }

  if (name === "sandbox") {
    // Throws unless the stand-in is switched on, so never in production.
    const sandbox = (deps.sandbox ?? (() => sandboxFromEnv(deps.env)))();
    const ref = deps.newId();
    await deps.start(name, ref);
    const session = await sandbox.createSession(ref);
    return answer(session.sdkConfig, session.sessionToken);
  }

  console.error("unknown verification provider", name);
  throw new AppError("verification_unavailable", "Verification isn't available right now.", 503);
}
