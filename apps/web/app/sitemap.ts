import type { MetadataRoute } from "next";
import { siteUrl } from "@/lib/env";

export const dynamic = "force-dynamic";

export default function sitemap(): MetadataRoute.Sitemap {
  return ["", "/download", "/safety", "/child-safety", "/privacy", "/terms", "/contact"].map(
    (path) => ({ url: `${siteUrl()}${path}` }),
  );
}
