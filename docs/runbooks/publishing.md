# Publishing to Google Play and the App Store

The pictures, texts and form answers are in [apps/mobile/store](../../apps/mobile/store/README.md).
These are your steps, in order. Nothing here has been submitted anywhere.

## What only you can do

- Form or use a company, get its D-U-N-S number, open the two developer accounts and pay for them.
- Choose the name and the app id, and check that the name is free to use.
- Have a lawyer approve the privacy policy, terms, community rules and child safety standards.
- Make the signing keys and keep them safe.
- Make the declarations. You are the one stating they are true.
- Name a child safety contact who answers, and have staff who review profiles and reports.
- Press Submit, and answer the reviewers.

## 1. Decide before anything is uploaded

- **The name.** "Mila" is a placeholder and several dating and chat apps already use it (see the
  [store README](../../apps/mobile/store/README.md#the-name)). Apple refuses a name that is taken.
  Pick the final one and have it changed in the app, the website, the listing texts and the graphics
  before the first upload.
- **The app id.** `app.mila` is a placeholder. It can never change once published.
- **The domain.** It is built into the app and into both stores' forms.
- **Cities and events.** The listing says Mila starts in Bengaluru and has events run by hosts. If
  either is not so on the day, edit the listing texts and, for events, drop the sixth screenshot.
- **Countries.** India only, unless you have a reason and have read
  [the declarations](../../apps/mobile/store/declarations/ratings-and-declarations.md).
- **Payments stay off** for the first review.
- **Ask about the date pass before you sell it.** Once the app is approved, and before switching
  **Payments enabled** on for members, send each store a build that shows the pass to review and ask
  outright whether a table at a café with a fixed first-date order may be paid outside the store's
  own billing. Billing through the stores is not built: if one refuses, payments stay off.

## 2. Have the service live

Follow [production.md](production.md) on the final domain. Before a store looks at it:

1. Every company detail is filled in, the legal texts are approved, and `LEGAL_APPROVED` is `yes`:
   the pages must not say "Draft".
2. `sudo mila doctor` has no `FAIL`.
3. These open in a private window: `/privacy`, `/terms`, `/community-rules`, `/child-safety`,
   `/delete-account`, `/contact`.
4. The mail for support, the grievance officer and privacy is read by someone.

## 3. Open the developer accounts

Do this early: verifying a company can take weeks.

- **Apple Developer Program** (99 USD a year), as an **organization**. A dating app holds sensitive
  information, so Apple expects a company, not a person.
- **Google Play Console** (25 USD once), as an **organization**. A personal account must first run a
  closed test with at least 12 people for 14 days in a row before it may publish.
- A **Firebase** project for push notifications, and an APNs key uploaded to it for iPhones.

## 4. Make the keys and build

1. Android: `apps/mobile/tool/make_keystore.sh`, then copy the file and password somewhere safe,
   twice. Add the four `ANDROID_…` secrets in GitHub.
2. iPhone: the App ID (with Push Notifications and Associated Domains), a distribution certificate,
   an App Store profile and an App Store Connect API key, then the six secrets. Both are set out in
   [the app's README](../../apps/mobile/README.md#releasing).
3. Add the GitHub variables (server address, publishable key, `LINK_HOST`, Firebase).
4. Tag the commit `app-v1.0.0` and push the tag. The `mobile-release` workflow makes `mila.aab` for
   Play and sends the iPhone build to TestFlight.

The repository is public, so the release files are too. They hold no secrets, but anyone can
download them.

Every later upload needs a higher build number: start a new run, don't re-run an old one.

## 5. Make the review accounts

Reviewers can't receive an Indian text message, so they get test numbers with fixed codes. Test
accounts only ever meet test accounts.

On the server:

```sh
sudo mila seed-test --city blr --count 8
sudo mila test-login add +910000000002 60
```

The first prints three numbers and their codes. `+910000000002` (a woman) is **account A**,
`+910000000001` is **account B**, `+910000000003` is **account C**. The second command gives A a new
code and keeps all the codes working for 60 days (the most). If your numbers differ, use yours; the
names are on the staff site under `/admin/members`, marked Test.

Then on the staff site and in the web app (`https://<your domain>/app/`, one private window for each
account; sign in with "I already have an account" and type the ten digits, which start `00`):

1. `/admin/config`: open Bengaluru (**Open to members**). **Weekly introductions** can stay off:
   the introductions below are made by hand, and real members wait for the launch gate
   ([production.md](production.md), section 12).
2. `/admin/venues`: **Add a café**, tick **Test café**, then **Add weekly times**.
3. `/admin/config`: set **Intro window hours** to 168, so an introduction waits a week for the
   reviewer.
4. `/admin/matches/introduce`: introduce A and B. In the app, say yes as B, then yes as A, pick a
   time as A and confirm it as B. Send a message from each. A now has a booked date with a chat.
5. Introduce A and C, and say yes as C. Leave A's answer to the reviewer.
6. While a review is waiting, look at account A every two days. Redo step 4 or 5 if the date has
   passed or the introduction has closed.

Put the numbers and codes into
[listing/review-notes.txt](../../apps/mobile/store/listing/review-notes.txt) **in the store's form,
not in the repository**.

## 6. Google Play

1. Create the app: its name, English (India), App, Free.
2. **Testing, Internal testing**: upload `mila.aab` from the GitHub release. Keep **Play App
   Signing** on. Install it from the test link on a real phone and go through sign-in, the camera,
   a notification and a link to `https://<your domain>/i/<code>`.
3. **Test and release, Setup, App integrity**: copy the app signing key's SHA-256 and add it to
   `ANDROID_CERT_SHA256` on the server (comma separated, beside your upload key's), with
   `ANDROID_PACKAGE`.
4. **Store presence, Main store listing**: the texts in `listing/play`, `graphics/play-icon-512.png`,
   `graphics/play-feature-graphic.png`, and the pictures in `screenshots/play` (phone, 7-inch,
   10-inch). Category **Dating**. Give your support email and website.
5. **App content**: every line of
   [ratings-and-declarations.md](../../apps/mobile/store/declarations/ratings-and-declarations.md)
   and [play-data-safety.md](../../apps/mobile/store/declarations/play-data-safety.md).
6. Countries: India.
7. A personal account only: **Closed testing**, 12 people opted in for 14 days, then apply for
   production.
8. **Production**: create a release with the tested bundle and send it for review.

## 7. App Store

1. App Store Connect, **Apps, +**: the name, English (India), your bundle id.
2. Wait for the build to show under **TestFlight**, install it on a real iPhone and iPad and go
   through the same checks as above.
3. The version page: the texts in `listing/apple`; support URL `https://<your domain>/contact`;
   marketing URL `https://<your domain>`; copyright with your company's name. Pictures from
   `screenshots/apple`: iPhone 6.9" and 6.3", iPad 13". The `iphone-duo` sets are for Apple's folding
   iPhone, asked for from April 2027. "What's New" (`release-notes.txt`) appears from the second
   version on.
4. **App Information**: privacy policy URL `https://<your domain>/privacy`, category, age rating.
   **App Privacy**: [apple-app-privacy.md](../../apps/mobile/store/declarations/apple-app-privacy.md).
5. **Pricing and Availability**: free, India.
6. **App Review Information**: tick "Sign-in required", put account A's number and code as user name
   and password, paste the filled review notes, and give a phone number where you will answer.
7. Add the build, choose to release by hand, and submit.

If it is refused, answer in the Resolution Center; don't upload again until you have read why. The
likeliest questions are about dating apps having to be different (the review notes answer it) and,
if payments are ever on, the date pass.

## 8. After approval

- `/admin/config`: put both store addresses in **App store addresses**, and set **Intro window
  hours** back to 48.
- On the server: `APPLE_APP_ID` (`<team id>.<bundle id>`), so links open the iPhone app.
- `sudo mila test-login off` removes the fixed codes, and `sudo mila purge-test` the test accounts.
  Make them again (step 5) before each update is reviewed.
- Turn on the store's crash and review emails, and reply to reviews and policy notices.

## 9. The APK on your own website

Android now asks that apps installed outside Play come from a verified developer: since September
2026 in Brazil, Indonesia, Singapore and Thailand, and everywhere during 2027. Your Play account
covers it: in Play Console, register the package name with your upload key's fingerprint as well.
Do it before the rule reaches India, or the download from your site will stop installing.

## Every year

- Renew the Apple membership, certificate and profile, and update the GitHub secrets.
- Each August, Google asks for a newer Android version: update Flutter and release.
- Re-read both stores' rules and redo the declarations when the app collects something new.
- Remake the pictures when screens change (the store README says how).
