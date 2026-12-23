import type { MetadataRoute } from "next";
import { siteUrl } from "@/lib/env";

export const dynamic = "force-dynamic";

export default function robots(): MetadataRoute.Robots {
  return {
    rules: {
      userAgent: "*",
      allow: "/",
      disallow: ["/admin", "/partner", "/home", "/login", "/auth", "/i/", "/p/", "/e/", "/intro/", "/d/", "/s/"],
    },
    sitemap: `${siteUrl()}/sitemap.xml`,
  };
}
