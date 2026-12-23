// Where the app can be had. An unset link is never shown.

type Env = Readonly<Record<string, string | undefined>>;
type Stores = { ios: string | null; android: string | null } | undefined;

/** Only web addresses, or a path on this site, can become a link. */
export function safeLink(value: string | null | undefined): string | null {
  const link = value?.trim();
  if (!link) return null;
  return /^(https?:\/\/|\/(?!\/))/.test(link) ? link : null;
}

export function downloads(stores: Stores, env: Env) {
  const apk = safeLink(env.ANDROID_APK_URL);
  const size = Number(env.ANDROID_APK_SIZE);
  const sha256 = env.ANDROID_APK_SHA256?.trim().toLowerCase();
  const play = safeLink(stores?.android);
  return {
    play,
    // The store, once there, replaces the file.
    apk:
      !play && apk
        ? {
            url: apk,
            version: env.ANDROID_APK_VERSION?.trim() || null,
            size: Number.isInteger(size) && size > 0 ? size : null,
            sha256: sha256 && /^[0-9a-f]{64}$/.test(sha256) ? sha256 : null,
          }
        : null,
    appStore: safeLink(stores?.ios),
    web: safeLink(env.WEB_APP_URL),
  };
}
