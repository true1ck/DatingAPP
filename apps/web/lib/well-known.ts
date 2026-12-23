// The files that let phones open our links in the app.

/** Paths the app handles (mirrors its link table). */
export const APP_LINK_PATHS = ["/i/*", "/p/*", "/e/*", "/intro/*", "/d/*", "/verified"];

type Env = Readonly<Record<string, string | undefined>>;

const list = (value: string | undefined) =>
  (value ?? "")
    .split(",")
    .map((item) => item.trim())
    .filter(Boolean);

/** Android's assetlinks.json, or null when not set up. */
export function assetLinks(env: Env) {
  const packageName = env.ANDROID_PACKAGE?.trim();
  const fingerprints = list(env.ANDROID_CERT_SHA256).map((f) => f.toUpperCase());
  if (!packageName || fingerprints.length === 0) return null;
  // 32 bytes in hex, colon separated. A wrong one fails silently on phones.
  if (!fingerprints.every((f) => /^([0-9A-F]{2}:){31}[0-9A-F]{2}$/.test(f))) return null;
  return [
    {
      relation: ["delegate_permission/common.handle_all_urls"],
      target: {
        namespace: "android_app",
        package_name: packageName,
        sha256_cert_fingerprints: fingerprints,
      },
    },
  ];
}

/** Apple's app site association, or null when not set up. */
export function appleAssociation(env: Env) {
  const appIds = list(env.APPLE_APP_ID).filter((id) => /^[A-Z0-9]{10}\.[A-Za-z0-9.-]+$/.test(id));
  if (appIds.length === 0) return null;
  return {
    applinks: {
      details: [{ appIDs: appIds, components: APP_LINK_PATHS.map((path) => ({ "/": path })) }],
    },
  };
}
