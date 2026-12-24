import type { MetadataRoute } from "next";
import { siteUrl } from "@/lib/env";

export const dynamic = "force-dynamic";

export default function sitemap(): MetadataRoute.Sitemap {
  return [
    "",
    "/download",
    "/cafes",
    "/safety",
    "/child-safety",
    "/community-rules",
    "/privacy",
    "/terms",
    "/refunds",
    "/contact",
    "/delete-account",
  ].map((path) => ({ url: `${siteUrl()}${path}` }));
}
