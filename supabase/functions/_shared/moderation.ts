// Automatic photo checks (plan section 16). With no provider configured every
// photo goes to staff review.
import type { PhotoMime } from "./image.ts";

export interface PhotoCheck {
  decision: "approved" | "pending" | "rejected";
  reason: "no_face" | "not_matching_selfie" | "inappropriate" | null;
  hasFace: boolean | null;
  matchesSelfie: boolean | null;
  labels: unknown;
}

export interface PhotoInput {
  bytes: Uint8Array;
  mime: PhotoMime;
  position: number;
  loadSelfie(): Promise<Uint8Array | null>;
}

export interface PhotoModerator {
  check(photo: PhotoInput): Promise<PhotoCheck>;
}

const unchecked: PhotoCheck = {
  decision: "pending",
  reason: null,
  hasFace: null,
  matchesSelfie: null,
  labels: null,
};

export const manualModerator: PhotoModerator = { check: () => Promise.resolve(unchecked) };

export interface FaceApi {
  moderationLabels(
    bytes: Uint8Array,
  ): Promise<{ name: string; parent: string; confidence: number }[]>;
  faceCount(bytes: Uint8Array): Promise<number>;
  facesMatch(selfie: Uint8Array, photo: Uint8Array): Promise<boolean>;
}

/**
 * The set of banned members' faces (plan section 16), at the same provider.
 * With no provider there is none, and staff compare by eye.
 */
export interface BannedFaces {
  /** Banned faces the picture's face looks like; none when it holds no face. */
  searchBanned(bytes: Uint8Array): Promise<{ faceId: string; similarity: number }[]>;
  /** Adds the face, under `label`; null when the picture holds none. */
  addBanned(bytes: Uint8Array, label: string): Promise<string | null>;
  removeBanned(faceId: string): Promise<void>;
}

// Matched loosely on purpose: the label names changed between Rekognition's
// model versions, and anything doubtful goes to a person.
const forbidden = /(?<!non-)explicit|hate symbol/i;
const doubtful = /explicit|nudity|suggestive|violence|disturbing|drug|hate/i;

export function automaticModerator(api: FaceApi): PhotoModerator {
  return {
    async check({ bytes, mime, position, loadSelfie }) {
      // Rekognition takes JPEG up to 5 MB inline.
      if (mime !== "image/jpeg" || bytes.length > 5 * 1024 * 1024) return unchecked;

      const labels = await api.moderationLabels(bytes);
      const flagged = (pattern: RegExp, confidence: number) =>
        labels.some((l) => l.confidence >= confidence && pattern.test(`${l.parent} ${l.name}`));
      const reject = (reason: PhotoCheck["reason"], hasFace: boolean | null): PhotoCheck => ({
        decision: "rejected",
        reason,
        hasFace,
        matchesSelfie: null,
        labels,
      });
      if (flagged(forbidden, 90)) return reject("inappropriate", null);

      const hasFace = (await api.faceCount(bytes)) > 0;
      const isMain = position === 0;
      if (isMain && !hasFace) return reject("no_face", false);

      let matchesSelfie: boolean | null = null;
      const selfie = hasFace ? await loadSelfie() : null;
      if (selfie) matchesSelfie = await api.facesMatch(selfie, bytes);
      if (isMain && matchesSelfie === false) return reject("not_matching_selfie", true);

      const needsPerson = flagged(doubtful, 50) || (isMain && matchesSelfie === null);
      return {
        decision: needsPerson ? "pending" : "approved",
        reason: null,
        hasFace,
        matchesSelfie,
        labels,
      };
    },
  };
}
