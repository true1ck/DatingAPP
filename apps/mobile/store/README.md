# Store material

Everything Google Play and the App Store ask for. The steps for using it are in
[docs/runbooks/publishing.md](../../../docs/runbooks/publishing.md). Nothing has been submitted.

| Folder | What it is |
| --- | --- |
| `listing/play`, `listing/apple` | Names, descriptions, keywords and release notes (English, India) |
| `listing/captions.json` | The caption on each screenshot |
| `listing/review-notes.txt` | Sign-in instructions for the reviewers, to fill in on the store's form |
| `declarations` | Data safety, App Privacy, ratings and other forms |
| `graphics` | Play icon (512) and feature graphic (1024 x 500) |
| `screenshots` | Six screens at each size: Android phone and tablets, iPhone, iPad, folding iPhone |
| `make` | The scripts that draw and take the pictures |

`apps/mobile/test/platform/store_material_test.dart` checks the text lengths, picture sizes and that
the iOS privacy manifest matches the App Privacy answers.

## The pictures

The screenshots are the real app, the release web build of the same code, showing invented members.
Their portraits, the café and the event pictures are drawn by `make/art.mjs`: no photograph, no real
person. They have no phone status bar. If you would rather show the Android or iPhone build, take the
same six screens on a device and keep the captions.

To remake them, with a local stack running (see `docs/runbooks/environments.md`):

```sh
cd apps/mobile && tool/gen.sh && flutter gen-l10n
flutter build web --release --no-web-resources-cdn --dart-define=MILA_ENV=prod \
  --dart-define=SUPABASE_URL=<API_URL> --dart-define=SUPABASE_PUBLISHABLE_KEY=<PUBLISHABLE_KEY>
cd ../.. && npm ci
node apps/mobile/store/make/screenshots.mjs     # ONLY=play/phone for one size
node apps/mobile/store/make/graphics.mjs        # STORE_NAME=... for another name
```

The screenshot script adds its own members, cafés and events to the local database and removes them
when it ends. It takes about ten minutes for all sizes.

## The name

Searched on 25 December 2026, from search results only (the store pages themselves could not be
opened): **"Mila" is already used on both stores by other dating and chat apps.**

- [Mila - Meet Your Match](https://appadvice.com/app/mila-meet-your-match/1540559357), a dating app
  (App Store, launched 2021 on both stores).
- [Mila: Dating & Date Ideas](https://play.google.com/store/apps/details?id=com.vampire.mila), a
  dating app on Play (one tracker says it has since been removed).
- [Mila: AI Roleplay Game](https://play.google.com/store/apps/details?id=com.flirtly.aidate), an AI
  companion app, listed also as "Mila - Easy Talks".
- [Mila - Live, Video, Call](https://apps.apple.com/gb/app/mila-live-video-call/id6740264607), a chat
  app on the App Store.
- [DilMila](https://play.google.com/store/apps/details?id=com.dil.mila), a well-known South Asian
  dating app with a close name.

So choose another name, or at least a longer one, and have a trade mark search done. The listing
texts use "Mila: Café First Dates" until then.

## What was checked

On 25 December 2026. Rules change: read them again before you submit.

Read in full:

- Apple: [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/) (1.2 user
  content, 2.1 demo account, 2.3 metadata, 4.3(b) dating, 4.8, 5.1.1),
  [dating apps are rated 18+](https://developer.apple.com/news/?id=yxkh08us),
  [screenshot sizes](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications),
  [age ratings](https://developer.apple.com/help/app-store-connect/reference/app-information/age-ratings-values-and-definitions/),
  [App Privacy](https://developer.apple.com/app-store/app-privacy-details/),
  [export compliance](https://developer.apple.com/help/app-store-connect/reference/app-information/export-compliance-documentation-for-encryption/).
- Android: [developer verification](https://developer.android.com/developer-verification) and its
  [timeline](https://developer.android.com/developer-verification/guides/distributor-resources).

Seen only as search summaries, because `support.google.com` could not be opened, so **read these
yourself**:

- Play: [child safety standards](https://support.google.com/googleplay/android-developer/answer/14747720),
  [age-restricted content](https://support.google.com/googleplay/android-developer/answer/16302250)
  and [Restrict Minor Access](https://support.google.com/googleplay/android-developer/answer/9285070),
  [user content](https://support.google.com/googleplay/android-developer/answer/9876937),
  [account deletion](https://support.google.com/googleplay/android-developer/answer/13327111),
  [data safety](https://support.google.com/googleplay/android-developer/answer/10787469),
  [pictures](https://support.google.com/googleplay/android-developer/answer/9866151),
  [sign-in details for review](https://support.google.com/googleplay/android-developer/answer/15748846),
  [testing before production](https://support.google.com/googleplay/android-developer/answer/14151465),
  [target API level](https://support.google.com/googleplay/android-developer/answer/11926878).
