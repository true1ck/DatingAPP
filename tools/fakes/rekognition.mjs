// AWS Rekognition, as far as the functions use it: the same request and answer
// shapes over the SDK's JSON protocol. It can't see faces, so a face here is the
// picture itself: two match only when they are the same bytes, and a picture
// holding the text "no-face" has none.
import { createHash, randomUUID } from "node:crypto";

/** collection id -> Map(face id -> { hash, label }) */
const collections = new Map();

const refused = (name) => [400, { __type: name, message: name }];

async function readBody(request) {
  let raw = "";
  for await (const chunk of request) {
    raw += chunk;
    if (raw.length > 16_000_000) throw new Error("too large");
  }
  return JSON.parse(raw);
}

const picture = (image) => Buffer.from(image?.Bytes ?? "", "base64");
const hasFace = (bytes) => bytes.length > 0 && !bytes.includes("no-face");
const hash = (bytes) => createHash("sha256").update(bytes).digest("hex");

export async function rekognition(request, url) {
  if (request.method !== "POST" || !url.pathname.startsWith("/rekognition")) return null;
  if (!request.headers.authorization?.startsWith("AWS4-HMAC-SHA256 ")) {
    return [403, { __type: "UnrecognizedClientException" }];
  }
  const action = String(request.headers["x-amz-target"] ?? "").split(".")[1];
  const body = await readBody(request);
  const faces = collections.get(body.CollectionId);
  switch (action) {
    case "DetectModerationLabels":
      return [200, { ModerationLabels: [] }];
    case "DetectFaces":
      return [200, { FaceDetails: hasFace(picture(body.Image)) ? [{ Confidence: 99 }] : [] }];
    case "CompareFaces":
      return [200, {
        FaceMatches: hasFace(picture(body.TargetImage)) ? [{ Similarity: 99 }] : [],
      }];
    case "CreateCollection":
      if (faces) return refused("ResourceAlreadyExistsException");
      collections.set(body.CollectionId, new Map());
      return [200, { StatusCode: 200 }];
    case "IndexFaces": {
      if (!faces) return refused("ResourceNotFoundException");
      const bytes = picture(body.Image);
      if (!hasFace(bytes)) return [200, { FaceRecords: [] }];
      const id = randomUUID();
      faces.set(id, { hash: hash(bytes), label: body.ExternalImageId });
      return [200, {
        FaceRecords: [{ Face: { FaceId: id, ExternalImageId: body.ExternalImageId } }],
      }];
    }
    case "SearchFacesByImage": {
      if (!faces) return refused("ResourceNotFoundException");
      const bytes = picture(body.Image);
      if (!hasFace(bytes)) return refused("InvalidParameterException");
      return [200, {
        FaceMatches: [...faces].filter(([, f]) => f.hash === hash(bytes)).map(([id, f]) => ({
          Similarity: 99.9,
          Face: { FaceId: id, ExternalImageId: f.label },
        })),
      }];
    }
    case "DeleteFaces":
      if (!faces) return refused("ResourceNotFoundException");
      for (const id of body.FaceIds ?? []) faces.delete(id);
      return [200, { DeletedFaces: body.FaceIds ?? [] }];
    default:
      return refused("UnknownOperationException");
  }
}
