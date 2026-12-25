// Cashfree Secure ID: liveness of a selfie, the Aadhaar or driving licence
// record through DigiLocker, and a face comparison.
//
// NOT VERIFIED AGAINST THE VENDOR. Written from the outline of its public
// pages; the field names have never met the real service. It stays off unless
// VERIFICATION_PROVIDER (or app_config verification_mode) is "cashfree" and
// both keys are set. Try it in Cashfree's sandbox (CASHFREE_ENV=sandbox)
// before using it for real. Anything unclear goes to a person.
import { type Env, processEnv, vendorUrl } from "./stage.ts";

/** What the member shares through DigiLocker. */
export type IdDocument = "aadhaar" | "driving_licence";

/** Cashfree's names for them. */
const CASHFREE_DOCUMENT: Record<IdDocument, string> = {
  aadhaar: "AADHAAR",
  driving_licence: "DRIVING_LICENSE",
};

export interface IdRecord {
  name: string | null;
  /** YYYY-MM-DD. */
  dob: string | null;
  gender: "man" | "woman" | null;
  last4: string | null;
  photo: Uint8Array | null;
}

export interface CashfreeClient {
  liveness(selfie: Uint8Array): Promise<"live" | "not_live" | "unclear">;
  /** 0 to 1, or null when the service gave no score. */
  faceMatch(selfie: Uint8Array, document: Uint8Array): Promise<number | null>;
  createLink(linkId: string, redirectUrl: string, document: IdDocument): Promise<string>;
  linkStatus(linkId: string): Promise<"pending" | "authenticated" | "expired" | "denied">;
  record(linkId: string, document: IdDocument): Promise<IdRecord | null>;
}

const text = (value: unknown) => (typeof value === "string" && value !== "" ? value : null);

/** Cashfree writes dates as DD-MM-YYYY; the other way round is read too. */
export function isoDate(value: unknown): string | null {
  const given = typeof value === "string" ? value : "";
  const match = /^(\d{2})[-/](\d{2})[-/](\d{4})$/.exec(given);
  const iso = match
    ? `${match[3]}-${match[2]}-${match[1]}`
    : /^\d{4}-\d{2}-\d{2}$/.test(given)
    ? given
    : null;
  if (!iso) return null;
  const date = new Date(`${iso}T00:00:00Z`);
  return !Number.isNaN(date.getTime()) && date.toISOString().startsWith(iso) ? iso : null;
}

function decode(base64: unknown): Uint8Array | null {
  if (typeof base64 !== "string" || base64 === "") return null;
  try {
    const data = atob(base64.replace(/^data:[^,]*,/, ""));
    return Uint8Array.from(data, (c) => c.charCodeAt(0));
  } catch {
    return null;
  }
}

export function cashfreeFromEnv(
  env: Env = processEnv,
  fetchFn: typeof fetch = fetch,
): CashfreeClient | null {
  const id = env("CASHFREE_CLIENT_ID");
  const secret = env("CASHFREE_CLIENT_SECRET");
  if (!id || !secret) return null;
  const real = env("CASHFREE_ENV") === "sandbox"
    ? "https://sandbox.cashfree.com"
    : "https://api.cashfree.com";
  const base = `${vendorUrl("verification", "CASHFREE_BASE_URL", real, env)}/verification`;

  async function request(path: string, body?: FormData | Record<string, unknown>) {
    const form = body instanceof FormData;
    const response = await fetchFn(`${base}${path}`, {
      method: body ? "POST" : "GET",
      headers: {
        "x-client-id": id!,
        "x-client-secret": secret!,
        ...(body && !form ? { "content-type": "application/json" } : {}),
      },
      body: body ? (form ? body : JSON.stringify(body)) : undefined,
      signal: AbortSignal.timeout(20_000),
    });
    const answer = await response.json().catch(() => null);
    // The response can quote the person, so only the status is logged.
    if (!response.ok || !answer) {
      throw new Error(`cashfree ${path.split("?")[0]} ${response.status}`);
    }
    return answer as Record<string, unknown>;
  }

  const image = (bytes: Uint8Array) => new Blob([new Uint8Array(bytes)], { type: "image/jpeg" });

  return {
    async liveness(selfie) {
      const form = new FormData();
      form.set("verification_id", crypto.randomUUID());
      form.set("image", image(selfie), "selfie.jpg");
      const answer = await request("/face-liveness", form);
      const live = answer.liveness;
      if (live === true || live === "true") return "live";
      if (live === false || live === "false") return "not_live";
      return "unclear";
    },
    async faceMatch(selfie, document) {
      const form = new FormData();
      form.set("verification_id", crypto.randomUUID());
      form.set("first_image", image(selfie), "selfie.jpg");
      form.set("second_image", image(document), "document.jpg");
      const score = Number((await request("/face-match", form)).face_match_score);
      if (!Number.isFinite(score) || score < 0 || score > 100) return null;
      return score > 1 ? score / 100 : score;
    },
    async createLink(linkId, redirectUrl, document) {
      const answer = await request("/digilocker", {
        verification_id: linkId,
        document_requested: [CASHFREE_DOCUMENT[document]],
        redirect_url: redirectUrl,
        user_flow: "signup",
      });
      const url = text(answer.url);
      if (!url?.startsWith("https://") && !url?.startsWith("http://")) {
        throw new Error("cashfree gave no link");
      }
      return url;
    },
    async linkStatus(linkId) {
      const answer = await request(`/digilocker?verification_id=${encodeURIComponent(linkId)}`);
      switch (answer.status) {
        case "AUTHENTICATED":
          return "authenticated";
        case "EXPIRED":
          return "expired";
        case "CONSENT_DENIED":
          return "denied";
        default:
          return "pending";
      }
    },
    async record(linkId, document) {
      const answer = await request(
        `/digilocker/document/${CASHFREE_DOCUMENT[document]}?verification_id=${
          encodeURIComponent(linkId)
        }`,
      );
      if (answer.status !== "SUCCESS") return null;
      // Only the Aadhaar field names have a vendor example behind them. What a
      // licence answer lacks sends the member to a person.
      const number = text(answer.uid) ?? text(answer.dl_number) ?? text(answer.license_number);
      return {
        name: text(answer.name),
        dob: isoDate(answer.dob ?? answer.date_of_birth),
        gender: answer.gender === "M" ? "man" : answer.gender === "F" ? "woman" : null,
        last4: number && /[A-Za-z0-9]{4}$/.test(number) ? number.slice(-4) : null,
        photo: decode(answer.photo_link ?? answer.photo),
      };
    },
  };
}
