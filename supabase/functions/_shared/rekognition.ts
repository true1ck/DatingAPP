// NOT YET TRIED against AWS. Loaded only when PHOTO_MODERATION=rekognition.
import { requireEnv } from "./env.ts";
import type { FaceApi } from "./moderation.ts";

export async function rekognitionApi(): Promise<FaceApi> {
  const sdk = await import("@aws-sdk/client-rekognition");
  const client = new sdk.RekognitionClient({
    region: requireEnv("AWS_REGION"),
    credentials: {
      accessKeyId: requireEnv("AWS_ACCESS_KEY_ID"),
      secretAccessKey: requireEnv("AWS_SECRET_ACCESS_KEY"),
    },
  });
  return {
    async moderationLabels(bytes) {
      const out = await client.send(
        new sdk.DetectModerationLabelsCommand({ Image: { Bytes: bytes }, MinConfidence: 50 }),
      );
      // The SDK's types don't come through the npm import here.
      const labels: { Name?: string; ParentName?: string; Confidence?: number }[] =
        out.ModerationLabels ?? [];
      return labels.map((l) => ({
        name: l.Name ?? "",
        parent: l.ParentName ?? "",
        confidence: l.Confidence ?? 0,
      }));
    },
    async faceCount(bytes) {
      const out = await client.send(new sdk.DetectFacesCommand({ Image: { Bytes: bytes } }));
      return out.FaceDetails?.length ?? 0;
    },
    async facesMatch(selfie, photo) {
      const out = await client.send(
        new sdk.CompareFacesCommand({
          SourceImage: { Bytes: selfie },
          TargetImage: { Bytes: photo },
          SimilarityThreshold: 90,
        }),
      );
      return (out.FaceMatches?.length ?? 0) > 0;
    },
  };
}
