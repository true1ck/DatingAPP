import { readFileSync } from "node:fs";
import { join } from "node:path";
import type { NextConfig } from "next";
import { PHASE_PRODUCTION_BUILD } from "next/constants";
import { assertNoBlanks, LEGAL_SETTING_NAMES } from "./lib/legal.ts";

// Next runs from apps/web; the shared packages and the app's fonts are above it.
const repoRoot = join(process.cwd(), "../..");

export default function config(phase: string): NextConfig {
  // `next typegen` loads the config as a build does, but publishes nothing.
  if (phase === PHASE_PRODUCTION_BUILD && !process.argv.includes("typegen")) {
    assertNoBlanks(process.env, (file) =>
      readFileSync(join(repoRoot, "packages/copy", file), "utf8"),
    );
  }
  const site = process.env.SITE_URL;

  return {
    poweredByHeader: false,
    reactStrictMode: true,
    output: "standalone",
    outputFileTracingRoot: repoRoot,
    turbopack: {
      root: repoRoot,
      // The texts in packages/copy are imported as strings.
      rules: { "*.md": { loaders: ["./md-loader.cjs"], as: "*.js" } },
    },
    // Fixed at build time: the pages show what the build checked.
    env: Object.fromEntries(
      LEGAL_SETTING_NAMES.flatMap((name) => {
        const value = process.env[name];
        return value ? [[name, value]] : [];
      }),
    ),
    experimental: {
      serverActions: {
        // Café pictures come in through a form: up to 8 MB, and the proxy stops at 10.
        bodySizeLimit: "9mb",
        // Form posts are only taken from the site itself.
        ...(site ? { allowedOrigins: [new URL(site).host] } : {}),
      },
    },
    async headers() {
      return [
        {
          source: "/:path*",
          headers: [
            { key: "X-Frame-Options", value: "DENY" },
            { key: "X-Content-Type-Options", value: "nosniff" },
            { key: "Referrer-Policy", value: "strict-origin-when-cross-origin" },
            { key: "Permissions-Policy", value: "camera=(self), microphone=(), geolocation=()" },
          ],
        },
        // The address holds a code or an id: keep it out of referrers and search.
        ...["/i/:code", "/p/:code", "/e/:code", "/intro/:id", "/d/:id", "/s/:token"].map((source) => ({
          source,
          headers: [
            { key: "Referrer-Policy", value: "no-referrer" },
            { key: "X-Robots-Tag", value: "noindex" },
          ],
        })),
      ];
    },
  };
}
