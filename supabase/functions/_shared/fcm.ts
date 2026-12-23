// Firebase Cloud Messaging, HTTP v1, with a Google service account.
//
// NOT YET TRIED against a live project. Requests, signing and error handling
// run against the stand-in in tools/fakes.

import { type Env, processEnv, vendorUrl } from "./stage.ts";

export const fcmBaseUrl = (env: Env = processEnv): string =>
  vendorUrl("push", "FCM_BASE_URL", "https://fcm.googleapis.com", env);

export const googleOauthUrl = (env: Env = processEnv): string =>
  vendorUrl("push", "GOOGLE_OAUTH_BASE_URL", "https://oauth2.googleapis.com", env);

// Who the token is asked of, whatever address the request goes to.
const AUDIENCE = "https://oauth2.googleapis.com/token";
const SCOPE = "https://www.googleapis.com/auth/firebase.messaging";
const TIMEOUT_MS = 10_000;

export interface ServiceAccount {
  projectId: string;
  clientEmail: string;
  privateKey: string;
  privateKeyId?: string;
}

/** The service account file from Firebase, as JSON or as base64 of it. */
export function parseServiceAccount(value: string): ServiceAccount {
  const text = value.trim().startsWith("{") ? value : atob(value.trim());
  const file = JSON.parse(text);
  const { project_id, client_email, private_key, private_key_id } = file;
  if (!project_id || !client_email || !private_key) {
    throw new Error("the service account lacks project_id, client_email or private_key");
  }
  if (!/^[a-z0-9-]+$/i.test(project_id)) throw new Error("the project id is not one");
  return {
    projectId: project_id,
    clientEmail: client_email,
    privateKey: private_key,
    privateKeyId: private_key_id,
  };
}

const base64url = (bytes: Uint8Array): string =>
  btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");

const encodeJson = (value: unknown): string =>
  base64url(new TextEncoder().encode(JSON.stringify(value)));

/** The signed assertion Google exchanges for an access token. */
export async function serviceAccountJwt(account: ServiceAccount, nowMs: number): Promise<string> {
  const pem = account.privateKey.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  const key = await crypto.subtle.importKey(
    "pkcs8",
    Uint8Array.from(atob(pem), (c) => c.charCodeAt(0)),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const issued = Math.floor(nowMs / 1000);
  const unsigned = `${encodeJson({ alg: "RS256", typ: "JWT", kid: account.privateKeyId })}.${
    encodeJson({
      iss: account.clientEmail,
      scope: SCOPE,
      aud: AUDIENCE,
      iat: issued,
      exp: issued + 3600,
    })
  }`;
  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    new TextEncoder().encode(unsigned),
  );
  return `${unsigned}.${base64url(new Uint8Array(signature))}`;
}

export interface PushMessage {
  title: string;
  body: string;
  data: Record<string, string>;
  /** Messages with the same value replace each other on the phone. */
  collapse?: string;
}

/**
 * sent: accepted. dead: the token will never work again. rejected: this message
 * was refused. retry: try later. auth: our key was refused.
 */
export type PushOutcome = "sent" | "dead" | "rejected" | "retry" | "auth";

export interface FcmOptions {
  fcmUrl?: string;
  oauthUrl?: string;
  fetchFn?: typeof fetch;
  now?: () => number;
}

export function fcmBody(token: string, message: PushMessage): Record<string, unknown> {
  const { title, body, data, collapse } = message;
  return {
    message: {
      token,
      notification: { title, body },
      data,
      android: {
        priority: "HIGH",
        ...(collapse ? { collapse_key: collapse, notification: { tag: collapse } } : {}),
      },
      apns: {
        headers: { "apns-priority": "10", ...(collapse ? { "apns-collapse-id": collapse } : {}) },
        payload: { aps: { sound: "default" } },
      },
    },
  };
}

export function fcmClient(account: ServiceAccount, options: FcmOptions = {}) {
  const fcmUrl = options.fcmUrl ?? fcmBaseUrl();
  const oauthUrl = options.oauthUrl ?? googleOauthUrl();
  const fetchFn = options.fetchFn ?? fetch;
  const now = options.now ?? Date.now;
  let cached: { token: string; until: number } | undefined;
  // One request for a token however many sends are waiting for it.
  let pending: Promise<string | PushOutcome> | undefined;

  async function fetchToken(): Promise<string | PushOutcome> {
    try {
      const response = await fetchFn(`${oauthUrl}/token`, {
        method: "POST",
        headers: { "content-type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({
          grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
          assertion: await serviceAccountJwt(account, now()),
        }).toString(),
        signal: AbortSignal.timeout(TIMEOUT_MS),
      });
      const body = await response.json().catch(() => null);
      if (!response.ok || !body?.access_token) {
        console.error("fcm_token_refused", response.status, body?.error ?? "");
        return response.status === 429 || response.status >= 500 ? "retry" : "auth";
      }
      // Renewed five minutes early.
      cached = { token: body.access_token, until: now() + (body.expires_in - 300) * 1000 };
      return cached.token;
    } catch (error) {
      console.error("fcm_token_failed", error instanceof Error ? error.name : "");
      // A key that can't be read is as bad as one that is refused.
      return error instanceof DOMException && error.name !== "TimeoutError" ? "auth" : "retry";
    }
  }

  async function accessToken(): Promise<string | PushOutcome> {
    if (cached && cached.until > now()) return cached.token;
    pending ??= fetchToken().finally(() => (pending = undefined));
    return await pending;
  }

  const isOutcome = (value: string): value is PushOutcome => value === "retry" || value === "auth";

  async function send(
    device: string,
    message: PushMessage,
    retried = false,
  ): Promise<PushOutcome> {
    const token = await accessToken();
    if (isOutcome(token)) return token;
    let response: Response;
    try {
      response = await fetchFn(`${fcmUrl}/v1/projects/${account.projectId}/messages:send`, {
        method: "POST",
        headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
        body: JSON.stringify(fcmBody(device, message)),
        signal: AbortSignal.timeout(TIMEOUT_MS),
      });
    } catch {
      return "retry";
    }
    if (response.ok) {
      await response.body?.cancel();
      return "sent";
    }
    const problem = await response.json().catch(() => null);
    const code: string = problem?.error?.details?.find((d: { errorCode?: string }) => d.errorCode)
      ?.errorCode ?? "";
    if (response.status === 404 || code === "UNREGISTERED" || code === "SENDER_ID_MISMATCH") {
      return "dead";
    }
    if (response.status === 401 || response.status === 403) {
      // The token may have been withdrawn early: get a new one, once.
      if (response.status === 401 && !retried) {
        if (cached?.token === token) cached = undefined;
        return await send(device, message, true);
      }
      console.error("fcm_auth_refused", response.status, code);
      return "auth";
    }
    if (response.status === 429 || response.status >= 500) return "retry";
    console.error("fcm_rejected", response.status, code);
    return "rejected";
  }

  return { send };
}
