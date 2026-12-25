// NOT YET TRIED against AWS. Loaded only when PHOTO_MODERATION=rekognition. The
// stand-in (tools/fakes) answers the same calls for tests.
import { requireEnv } from "./env.ts";
import type { BannedFaces, FaceApi } from "./moderation.ts";
import { vendorUrl } from "./stage.ts";

/** The collection that holds banned members' faces and nobody else's. */
const BANNED = "mila-banned-faces";

export async function rekognitionApi(): Promise<FaceApi & BannedFaces> {
  const sdk = await import("@aws-sdk/client-rekognition");
  const region = requireEnv("AWS_REGION");
  const real = `https://rekognition.${region}.amazonaws.com`;
  const endpoint = vendorUrl("faces", "REKOGNITION_BASE_URL", real);
  const client = new sdk.RekognitionClient({
    region,
    credentials: {
      accessKeyId: requireEnv("AWS_ACCESS_KEY_ID"),
      secretAccessKey: requireEnv("AWS_SECRET_ACCESS_KEY"),
    },
    ...(endpoint === real ? {} : { endpoint }),
  });
  const named = (error: unknown, name: string) => (error as { name?: string })?.name === name;
  const index = (bytes: Uint8Array, label: string) =>
    client.send(
      new sdk.IndexFacesCommand({
        CollectionId: BANNED,
        Image: { Bytes: bytes },
        ExternalImageId: label,
        MaxFaces: 1,
      }),
    );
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
    async searchBanned(bytes) {
      try {
        const out = await client.send(
          new sdk.SearchFacesByImageCommand({
            CollectionId: BANNED,
            Image: { Bytes: bytes },
            FaceMatchThreshold: 90,
            MaxFaces: 5,
          }),
        );
        const matches: { Similarity?: number; Face?: { FaceId?: string } }[] = out.FaceMatches ??
          [];
        return matches.flatMap((m) =>
          m.Face?.FaceId ? [{ faceId: m.Face.FaceId, similarity: m.Similarity ?? 0 }] : []
        );
      } catch (error) {
        // Nobody banned yet, or no face in the picture.
        if (
          named(error, "ResourceNotFoundException") || named(error, "InvalidParameterException")
        ) {
          return [];
        }
        throw error;
      }
    },
    async addBanned(bytes, label) {
      let out;
      try {
        out = await index(bytes, label);
      } catch (error) {
        if (!named(error, "ResourceNotFoundException")) throw error;
        try {
          await client.send(new sdk.CreateCollectionCommand({ CollectionId: BANNED }));
        } catch (made) {
          if (!named(made, "ResourceAlreadyExistsException")) throw made;
        }
        out = await index(bytes, label);
      }
      return out.FaceRecords?.[0]?.Face?.FaceId ?? null;
    },
    async removeBanned(faceId) {
      try {
        await client.send(
          new sdk.DeleteFacesCommand({ CollectionId: BANNED, FaceIds: [faceId] }),
        );
      } catch (error) {
        if (!named(error, "ResourceNotFoundException")) throw error;
      }
    },
  };
}
