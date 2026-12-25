# Mila member app

Flutter app for Android, iOS and the web. "Mila" and `app.mila` are placeholders.

## After cloning

Generated files are not committed. Run this once, and again after editing
`lib/l10n/parts`; without it nothing compiles:

```sh
tool/gen.sh                       # merges the strings, then flutter pub get
cp config/dev.example.json config/dev.json
flutter run --flavor dev --dart-define-from-file=config/dev.json   # Android
flutter run --dart-define-from-file=config/dev.json                # iOS, web
```

`config/*.json` is git-ignored. Everything in it ships inside the app, where
anyone can read it: never put a secret or service-role key there.

Checks: `dart format --output=none --set-exit-if-changed lib test test_contract tool`,
`flutter analyze`, `flutter test`.

## Releasing

The store listings, pictures and forms are in [store](store/README.md); the owner's steps are in
[docs/runbooks/publishing.md](../../docs/runbooks/publishing.md).

Push a tag such as `app-v1.0.0`. The `mobile-release` workflow builds, checks and
publishes a GitHub release with `mila.apk` (works on any phone), one smaller APK
per processor type, `mila.aab` for Google Play, and `SHA256SUMS`. It also builds
iOS, and uploads to TestFlight once the Apple secrets exist.

- The version comes from the tag, the build number from the workflow's run number.
- "Run workflow" in GitHub builds `prod` or `staging` without publishing a
  release. To upload again, start a new run: re-running one repeats its build
  number, which TestFlight refuses.
- **The repository is public, so releases, logs and artifacts are public too.**

### Settings (GitHub variables)

Settings, Secrets and variables, Actions, Variables. To give staging other
values, set them on a GitHub environment named `staging` (`prod` likewise).

| Variable | Value |
| --- | --- |
| `SUPABASE_URL` | The server's `https://` address. It is built into the app, so choose a lasting domain before the first release |
| `SUPABASE_PUBLISHABLE_KEY` | The publishable (anon) key. A secret key is refused |
| `LINK_HOST` | Domain whose links open the app, without `https://` |
| `SENTRY_DSN`, `POSTHOG_KEY`, `POSTHOG_HOST` | Optional |
| `FIREBASE_PROJECT_ID`, `FIREBASE_SENDER_ID` | For push; see below |
| `FIREBASE_ANDROID_API_KEY`, `FIREBASE_ANDROID_APP_ID` | |
| `FIREBASE_IOS_API_KEY`, `FIREBASE_IOS_APP_ID` | |

### Android

Make the upload key once, and back up the file and password. Without them,
installed apps can never be updated.

```sh
tool/make_keystore.sh             # writes ~/mila-upload.jks and says what to do next
```

Secrets: `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`,
`ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`. A prod release without them fails.
It is never signed with a debug key; staging may be.

To build on your own computer (Android SDK needed), export
`MILA_KEYSTORE_PATH`, `MILA_KEYSTORE_PASSWORD`, `MILA_KEY_ALIAS` and
`MILA_KEY_PASSWORD`, write `config/prod.json`, then
`tool/release_android.sh prod 1.0.0 1`. The files appear in `build/release/`.

The workflow's summary prints the website's settings for the release
(`ANDROID_APK_VERSION`, `_SIZE`, `_SHA256`, `ANDROID_CERT_SHA256`). For
`ANDROID_APK_URL` use
`https://github.com/<owner>/<repository>/releases/latest/download/mila.apk`, and
set `ANDROID_PACKAGE=app.mila`. If you publish on Google Play with Play App
Signing, add the certificate Play shows to `ANDROID_CERT_SHA256` (comma
separated), or links will not open the Play install.

### iOS

Needs the Apple Developer Program. Without it, iPhone users can only use the web
app; CI still proves that the iOS build compiles.

1. Register the App ID `app.mila` (or yours) with **Push Notifications** and
   **Associated Domains**, and create the app in App Store Connect.
2. Export an **Apple Distribution** certificate with its key as a `.p12`.
3. Create an **App Store** provisioning profile for that App ID. The build takes
   its bundle id and team from the profile.
4. Create an App Store Connect API key (role App Manager).

Secrets: `IOS_DISTRIBUTION_P12_BASE64`, `IOS_DISTRIBUTION_P12_PASSWORD`,
`IOS_PROVISIONING_PROFILE_BASE64` (both files through `base64`),
`APPSTORE_CONNECT_KEY_ID`, `APPSTORE_CONNECT_ISSUER_ID`,
`APPSTORE_CONNECT_KEY_P8` (the text of the `.p8` file). On the website set
`APPLE_APP_ID` to `<team id>.<bundle id>`.

Certificates and profiles last a year: renew them and update the secrets.

To run on your own iPhone, put `DEVELOPMENT_TEAM = <team id>` and, if needed,
`MILA_BUNDLE_ID = <your id>` in `ios/Flutter/Local.xcconfig` (git-ignored).

## Push notifications

Create a Firebase project with an Android app and an iOS app, and copy these from
`google-services.json` and `GoogleService-Info.plist` (commit neither file):
project id, sender id (project number), and each app's API key and app id. For
iPhones also upload an APNs key to Firebase. The server needs its own Firebase
service account, set as a server secret.

Without these settings the app has no push; reminders it schedules itself still
work.

## Web

```sh
flutter build web --release --base-href /app/ --no-web-resources-cdn \
  --dart-define-from-file=config/prod.json
```

## Icons and artwork

The mark and the welcome picture are original drawings in `tool/brand/`. After
changing them, run `npm ci` and `npx playwright install chromium` at the
repository root, then `node apps/mobile/tool/brand/render.mjs`. Android's vector
icons in `android/app/src/main/res/drawable/` repeat the mark's geometry by hand.
To use a licensed photograph instead, replace `assets/brand/welcome.webp`
(1440x2400; keep the subject in the middle).
