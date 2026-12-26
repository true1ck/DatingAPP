# API contract for the mobile app and the web

Status tags: **[EXISTS]** in the repository (shape copied from the SQL/TypeScript; WP0, migration `0016`, is in). **[CHANGE]** exists, and the work package named changes it. **[NEW WPn]** specified here, built in that work package. `WPn` is the work package that builds or changes the item. Build models from this file; if code and this file disagree once a package lands, that package must update this file.

## 1. Conventions

### 1.1 Types
| Here | JSON | Dart |
| --- | --- | --- |
| `uuid` | string | `String` |
| `ts` | string, ISO 8601 with offset (`2026-12-26T14:30:00+00:00`, optional fractional seconds) | `DateTime.parse(x)`; show in `Asia/Kolkata`, never the phone's zone |
| `date` | `YYYY-MM-DD` | `String` |
| `int` / `num` | number | `int` / `num` (never cast `num` with `as double`) |
| `T?` | key present, value may be `null` | nullable |
| paise | int | `int` |

**Test accounts** are numbers starting `+91 00`, which India never issues. Test members, cafés and events never meet real ones: they are invisible to each other, and putting them together is refused with `mixed_world`.

Every key listed is always present unless marked "absent". Clients must ignore unknown keys and map unknown enum strings to a fallback, so the server can add values without breaking old builds.

### 1.2 Enums
- `gender`: `woman | man | nonbinary`
- `onboarding_state`: `new | phone_verified | id_verified | interview_done | profile_submitted | approved | rejected | active | paused | banned | deleted`
- `verification_status`: `pending | passed | failed | expired`; `moderation_status`: `pending | approved | rejected`
- `importance`: `must | nice | none`; `intent`: `serious | marriage_1_2y | marriage_open | not_sure`
- `pass_reason`: `values | distance | attraction | timing | other | prefer_not`; `yes_target`: `profile | photo | prompt`
- `date_status`: `pending_slot | pending_payment | booked | cancelled | completed | no_show`
- `payment_status`: `created | authorized | captured | failed | refunded | partially_refunded`
- `report_category`: `fake | harassment | scam | safety | underage | inappropriate | no_show | other`
- `context_type`: `profile | intro | chat | date | event | feedback`
- `staff_role`: `owner | reviewer | safety | support | analyst`

### 1.3 Calling and errors
**RPC**: `POST /rest/v1/rpc/<name>`, JSON object of named parameters, headers `apikey` and `Authorization: Bearer <access token>`. Functions returning `void` answer 204 with no body. A business error is HTTP 400:
```json
{"code": "P0001", "message": "slot_taken", "details": "That time was just taken. Pick the other slot.", "hint": null}
```
In supabase_flutter: `PostgrestException.message` is the stable code, `.details` the sentence that may be shown. Other outcomes: 401 (token missing/expired: refresh, then sign in), 403 with code `42501` (a protected column or no grant; `message` is `protected_field` from our guard), 404 `PGRST202` (function unknown: the app is newer than the server).

**Edge Function**: `POST /functions/v1/<name>`, JSON body (send `{}` when there is no input), same headers. Errors use a different envelope:
```json
{"error": {"code": "rate_limited", "message": "Try again in a minute.", "fields": null, "retryable": true}}
```
Status: 400 `invalid_request` or business error, 401 `not_signed_in`, 403, 404, 405, 409, 429 `rate_limited`, 500 `server` (retryable), 502/503 provider trouble. Endpoints marked **Idem** read `Idempotency-Key: <uuid>`; keep the same key when retrying the same user action; replays return the stored response for 24 h.

The client maps both to one `AppError(code, message, retryable)`. Never show an unknown error's text; show a general sentence.

**Any member RPC can return**: `not_signed_in`, `account_closed` (banned or deleted). RPCs marked *consented* add `consent_required`. RPCs marked with states add `under_review` (when `profile_submitted`) and `wrong_step`; on those three call `get_onboarding` and follow `next_route`. These are not repeated below.

### 1.4 Pictures
The database returns **storage paths**, never URLs. The client calls Storage `createSignedUrls(paths, 3600)` on bucket `photos` with the member's own token, so storage policies decide again. A link lasts at most one hour: in production a longer `expiresIn` is refused with 400 `InvalidRequest`, so sign again when one has run out. (The photo links inside a data export are made by the server and last a day.) Use transform `width: 720, quality: 75` for profile pictures and `width: 160` for thumbnails (a transform needs a signed URL per picture: `createSignedUrl(path, 3600, transform: …)`). Cache by path, not by URL (the path changes when a picture changes). A picture the caller may not see arrives as `{"locked": true, "path": null}`: draw a neutral tile with a lock. A blurred version of the picture is **not** supplied, because a blurred copy still leaks the face.

## 2. Before sign-in

### `get_public_config()` [EXISTS] anon, authenticated
```json
{"maintenance": false, "maintenance_message": null,
 "min_app_version": {"ios": "0.0.0", "android": "0.0.0"},
 "store_url": {"ios": null, "android": null},
 "min_join_age": 21, "consent_notice_version": "v3", "notice_words_version": "v3",
 "notice_changed_on": "2026-12-25",
 "data_handling": {"hosting": "…", "identity": "…", "photo": "…", "others": ["SMS codes and messages: MSG91.", "…"],
                   "delete_days": 30, "inactive_months": 12},
 "drop_weekday": 4, "drop_time": "20:00", "intro_window_hours": 48, "note_max_chars": 140,
 "date_pass": {"enabled": false, "price_paise": 39900},
 "date_pass_free_genders": ["woman"],
 "verification_mode": "manual",
 "site_url": "https://example.com",
 "support_email": "…", "privacy_contact": {"name": "…", "email": "…"},
 "grievance_officer": {"name": "…", "email": "…"},
 "emergency_number": "112", "safety_phone": null}
```
`date_pass.enabled` is true only when the owner has switched payments on, the price is above ₹0 (at ₹0 dates book free) **and** the functions have reported that Razorpay keys are set (`payments-reconcile` checks every 5 minutes), so it can follow a change of keys by that long. When any of the three stops being true, dates waiting to be paid for are confirmed, both people get `date_booked`, and a payment that still arrives is returned. `verification_mode`: `manual | cashfree | sandbox`; a production database never reports `sandbox`. The functions' `VERIFICATION_PROVIDER`, when set, overrides it, so take the provider of a check from `verification-start` or `get_verification`, not from here. Until the owner fills them in, `site_url`, `support_email` and the contacts' `name` and `email` are `""`, and `maintenance_message`, `store_url.*` and `safety_phone` are `null`: treat `""` and `null` alike as not set up and hide the control. Call at every cold start; cache the last answer. `min_app_version` above the build → blocking update screen. `maintenance` true → blocking screen.

`data_handling` is everything in the privacy notice that the host and the settings decide; the app and the website show it and state none of it themselves. `hosting`, `identity` and `photo` are the host's `LEGAL_*` answers (`""`: say it has not been named). `others` are whole sentences about each other company the server is set up to use; where the server has not said (no `mila` install), they are worded "when switched on". `notice_words_version` names the words a build must carry (show "update the app" for a later one). `consent_notice_version` is what `accept_consents` records, and moves on (`v3`, `v4`, …) by itself when `data_handling` comes to say more than someone who agreed was told: a new name or sentence, or data kept longer. A sentence that only goes away asks nothing. `notice_changed_on` is the date (India time) the notice's text last changed; the privacy page gives it with the version.

### `cities` table read [EXISTS] anon, authenticated
`code text, name text, timezone text, is_open bool, weekly_matching_open bool`.

### `check_code(code text)` [EXISTS] anon, authenticated
→ `{"kind": "invite"|"partner"|"event", "city_code": string, "event_id": uuid?}`; `event_id` is set for `event` codes. Errors `code_invalid, code_used, code_expired, city_closed, rate_limited`. Checks only; redeeming happens after sign-in. POST only: any other method answers 405 `method_not_allowed`. An `event` code answers exactly `kind`, `city_code` and `event_id`: open `/events/{event_id}` for a signed-in member once the code is redeemed.

A refusal for the code of an approved event that was then cancelled also carries `"cancelled_event": {"title"?, "starts_at"}` beside `message: "code_expired"`.

Wrong codes are counted (only `code_invalid`): 30 per address in 15 minutes for `check_code`, 20 per member in an hour for `redeem_code`. After that the answer is HTTP **429** with the usual error body and `message: "rate_limited"`. The address is `X-Mila-Client-IP` when the proxy in front sends it, else the last entry of `X-Forwarded-For`; the production proxy must set it on requests to PostgREST and strip any a client sent.

### Phone sign-in (GoTrue) [EXISTS]
- `POST /auth/v1/otp {"phone": "+91XXXXXXXXXX"}` (`signInWithOtp`). Only `+91[6-9]` followed by nine digits. The code is 6 digits, valid **10 minutes** on our servers; resend allowed after 30 s; for one number, 5 per hour from one network address; after 15 from everywhere only an address that has not asked about it in the hour gets one, and 30 is the end (an IPv6 address counts as its /64). `auth-otp` sits in front of it at the same URL. It passes on the number, `create_user` and a captcha token and nothing else (`data` is dropped), refuses a body over 8 KB, and answers no request sooner than 1 second.
- `POST /auth/v1/verify` (`verifyOTP(type: sms)`). `auth-verify` sits in front of it at the same URL and locks a number or an email address after 5 wrong codes in 15 minutes: HTTP 429 `{"code": 429, "error_code": "over_request_rate_limit", "msg": "Too many wrong codes. Try again in 15 minutes."}`. That is GoTrue's own error shape, so `AuthException.statusCode == '429'` works unchanged. A right code clears the count. Wrong or expired code: 403 `otp_expired`. While the database can't be asked: 503.
- Refusals when sending a code, all `{"code", "error_code": "unknown", "msg"}`: 403 `Sign-up is by invitation.` (a foreign or landline number, or an email address nobody invited), 403 (a change of number), 422, 429 (30 s between codes, too many for one number in an hour, or 100 an hour from one network address), 500 `sms_failed` (no SMS vendor set up), 503 (texts today are at twice the day's limit). `msg` may be shown as it is, except `sms_failed`.
- **A sent code is answered the same whether or not a text goes out**, and no refusal depends on whose number it is. No text goes to a blocked number, or, once the day's texts have reached the part of the limit new numbers may use (70% by default), to a number without a confirmed account. A request with no text to go counts against its number and address only, never the day. A text the vendor refuses is also answered as sent; staff are alerted. So both code screens tell everyone, after half a minute, what to do if no code has come.
- A new account is made only for an Indian mobile number or an invited email address (`before-user-created` hook). Sign-in by email is for staff and partners; the app offers none.
- Session refresh is automatic. A 4xx on refresh means the session was revoked (ban, deletion): drop local data, go to `/welcome`.

## 3. Onboarding

### `get_onboarding()` [EXISTS]
→ `{"state": onboarding_state, "next_route": string, "missing": string[]}`. Routes: `/auth/phone, /blocked, /welcome, /consent, /join, /onboarding/verify, /onboarding/interview/{step}, /onboarding/written/{n}, /onboarding/preferences, /onboarding/profile, /onboarding/review, /intros`; steps and n start at 1 and follow the active questions sorted by `sort, id`, quick taps and written counted separately. `missing`: `consent | verification | invite_or_waitlist | interview | written_answers | preferences | profile`. **It works for every account state**; it is the router's only source.
At `id_verified` with first name, gender, interested_in, city, area or intent empty, `next_route` is `/onboarding/basics` and `missing` is `["basics"]`.
A deleted account inside its 30 days gets `next_route: "/restore"` and an extra key `"hard_delete_on": date` (otherwise absent).

### `my_refusal()` signed in
→ `null`, or `{"reason": "underage", "min_age": int}` when the caller's own account was refused as under age. It answers for an account already erased, because an access token still names it for up to an hour (kept as a hash of the account id for a day); it says nothing about any other account or number. The app asks when the server ends a session, and when `get_onboarding` finds no account (`/auth/phone`) or a deleted one, and says so on `/welcome`. The number also gets one text (`signup_refused_age`, variable `age`), since no sign-in code arrives at a blocked number.

### Consent and entry [EXISTS]
| Call | Returns | Errors |
| --- | --- | --- |
| `accept_consents(notice_version text, purposes text[])`; purposes `core_service, analytics, marketing, research` | void | `notice_outdated, invalid_purpose, core_service_required` |
| `redeem_code(code text)` *consented* | `{"kind","city_code","event_id","partner_id"?}` (`partner_id` for a partner or event code) or `{"already_member": true, "city_code": string?}` | as `check_code` |
| `join_waitlist(city_code text, gender gender, source text=null, code text=null)` *consented*. `source` is the tag of the link they followed (`?src=` or `utm_source`, 1 to 32 of `a-z0-9_.-`), `code` what they arrived with, usable or not. Recorded as `waitlist.source`: the tag, else `partner:CODE`, else `invite`, else `organic`; a code used later from the list fills in an `organic` one | `{"position_band": "soon"\|"weeks"\|"later", "admitted": bool}` | `gender_required, unknown_city, already_listed` |
| `create_invite()` states approved/active/paused | `{"code": string, "expires_at": ts}`; link is `{site_url}/i/{code}` | `no_invites_left` |

`already_listed` is not a failure to show: call `get_waitlist()`.

### `get_waitlist()` [EXISTS] signed in
→ `null` or `{"city_code","gender","position_band","joined_at": ts,"admitted": bool}`. Needed so `/join` can show the honest place after a restart.

### Verification
**`verification-start`** Edge **Idem** [EXISTS], body `{"document"?: "aadhaar"|"driving_licence"}` (what a Cashfree check asks DigiLocker for; `aadhaar` when left out) → `{"provider": string, "session_token": string, "sdk_config": object}`. A manual or Cashfree check that is still pending is **returned again with the same `ref`** and uses no try; that is how the app gets the `ref` back after a restart, also when `attempts_left` is 0. (A check still waiting for its selfie or DigiLocker is given up after a day.) Errors `already_verified, too_many_attempts` (3 new checks in 24 h), `consent_required, not_admitted, account_closed, verification_unavailable` (503). `sdk_config`:
- `provider: "manual"` → `{"ref": uuid, "steps": ["selfie", "call"], "call_window": "10:00-20:00"}`
- `provider: "cashfree"` → `{"ref": uuid, "steps": ["selfie", "digilocker"], "digilocker_url": string, "return_url": "{site_url}/verified", "document": string}`. Asking for the other document gets a new link. Open the URL in a custom tab / SFSafariViewController; no native vendor SDK. A link lives about ten minutes; call again for a fresh one. The return page is an app link; coming back proves nothing, always read `get_verification`.
- `provider: "sandbox"` → `{"sandbox": true, "ref": uuid}`. Exists only outside production; the app shows no control for it. Every call is a new check.

**`verification-selfie`** Edge **Idem** [EXISTS], multipart: `ref` (uuid), `selfie` (JPEG ≤ 5 MB, taken now with the front camera; the app must not offer the gallery) → `{"step": VerificationStep}`: `call` (manual, or Cashfree couldn't decide), `digilocker` (Cashfree) or `done` (failed the liveness test). Metadata is stripped and the picture is kept 30 days. Errors `not_found, invalid_image, no_face, too_large, already_done`.

**`verification_without_digilocker()`** → `{"step": "call"}`: the way out for someone who can't use DigiLocker, on the `digilocker` or `checking` step of a Cashfree check; staff then check the ID on the video call. Error `not_pending`.

**`get_verification()`** RPC [EXISTS]
```json
{"status": "none|pending|passed|failed|expired", "provider": "manual",
 "step": "start|selfie|digilocker|call|checking|done",
 "attempts_today": 1, "attempts_left": 2,
 "failure_reason": null, "call_window": "10:00-20:00", "started_at": "ts?"}
```
`failure_reason`: `liveness | face_mismatch | document | name | underage | provider | other`, only when `failed`. A `failed` or `expired` check answers `step: "start"` (another can be taken while `attempts_left`); `done` is a pass, or a refusal for age. Read `step` before asking for a selfie: on `call` it is already in. Poll every 3 s while in the foreground on `digilocker` or `checking`, up to 60 s, then say you will notify. On `call`, tell the member that staff will phone them for a short video check and to keep their ID at hand. Someone found under age, on the call or by a provider, is removed: their session stops working and the number is blocked. They are told why (`my_refusal`, and a text).

The outcome is a `verified` or `verification_failed` notification. When no push can be delivered it goes by text message, so ask for push permission when verification starts and let a waiting member open `/you/updates`.

`verification-webhook` is for providers, never for clients. With a photo provider (`PHOTO_MODERATION=rekognition`) every selfie is also compared with banned members' faces; a look-alike, or a comparison that could not be made, waits for staff (`step: "call"`) and never passes by itself.

**A later selfie (`get_standing().new_selfie`)** is asked of an approved member after more than half their photos change, after a "didn't match their profile" answer, every 12 months and when staff ask. The app sends it to `verification-selfie` with `ref` = `new_selfie.id` → `{"step": "call"}`; staff compare it with the photos. Meanwhile chats, booked dates and answers go on; new introductions (weekly, hand-picked and event picks) stop once `held` is true. Errors as above (`already_done` while one is waiting).

### Interview and preferences
Reads [EXISTS]: `interview_questions(id text, kind 'single'|'multi'|'scale'|'written', question text, options [{"id","label"}]?, feature text, sort int, is_active bool)`; own `interview_answers(user_id, question_id, choice_ids string[]?, scale_value 1..5?, written string?, updated_at)`; own `preferences(user_id, attribute, importance, value object, updated_at)`; `areas(id uuid, city_code, name, centroid)` (select `id,city_code,name`; `centroid` is binary).

| Call [EXISTS] | Returns | Errors |
| --- | --- | --- |
| `save_interview_answer(question_id text, choice_ids text[]?, scale_value int?, written text?)` states id_verified, interview_done, approved, rejected, active, paused | void | `invalid_choice, too_short` (<40), `too_long` (>400) |
| `save_preferences(items jsonb)`; items `[{"attribute","importance","value"}]` | `{"pool_size": int, "excluded_share": {attribute: num?}}`, musts only, `null` when the pool is under 20 people; warn above 0.85. `"matching": int?` is the number who meet all musts together, `null` under 20 | `invalid_preference` |
| `submit_interview()` | `{"state"}` | `wrong_step`; `incomplete` with `hint` = **JSON string** of an array: `first_name, gender, interested_in, city_code, area_id, intent, preferences, question:<id>` |

`value` by attribute: `age {"min":≥21,"max":≤99}`; `height {"min":≥120,"max":≤230}`; `travel_minutes {"max":5..180}`; `intent {"any_of": intent[]}`; `diet {"any_of": [veg|eggetarian|non_veg|vegan|jain]}`; `smoking`, `drinking {"any_of": [never|sometimes|often]}`; `children {"has_children": bool?, "any_of": [yes|no|open]?}` (absent when unset); `religion`, `languages {"any_of": string[1..20]}`, each ≤ 30 characters.

### Own profile
Read own `profiles` row [EXISTS]: `id, first_name, gender?, interested_in gender[], birth_date date?, city_code?, area_id?, intent?, job_title?, company?, education?, height_cm?, languages string[], religion?, diet?, smoking?, drinking?, has_children bool?, wants_children 'yes'|'no'|'open'?, onboarding_state, private_photos bool, paused_at ts?, invites_left int, review_note string?, created_at, updated_at`. Always name the columns: `select *` is refused (403, `42501`), because `reliability, ignored_weeks, cooldown_until, is_reviewed, last_intro_at, is_test, suspended_at, suspend_reason, suspended_by` are not granted to members.
Update by `PATCH` on: `first_name` (≤30), `gender` (can be corrected until the profile is first sent for review, then `protected_field`; someone the waitlist let straight in who corrects it to `man`, and came in by no invite or partner code, goes back into the line: `get_onboarding` answers `/join` from then until their turn, after the basics, and the profile can't be sent, `waitlisted`), `interested_in`, `city_code` (once), `area_id`, `intent`, `job_title` ≤60, `company` ≤60, `education` ≤80, `height_cm` 120–230, `languages`, `religion` ≤30, `diet`, `smoking`, `drinking`, `has_children`, `wants_children`, `private_photos`. Errors: `area_not_in_city` (P0001), `protected_field` (42501), 23514 for a length/range breach (including a language that is blank or over 30 characters), `contains_contact_details` (first name, job title, company, education, religion, languages), `invalid_name` (a first name with digits, emoji or symbols, or no letter), `too_many_languages` (>10) and `name_locked` (first name cannot change after approval; ask support).
`private_details` own row: read `user_id, phone_e164, email?, marketing_opt_in, updated_at`; update `email, marketing_opt_in`.

### Photos and prompts [EXISTS]
Read own `photos(id, user_id, storage_path, position 0..5, width?, height?, has_face?, matches_selfie?, moderation, created_at, rejection_reason?)`; `prompts(id text, question, category, is_active, sort)`; own `profile_prompts(id, user_id, prompt_id, answer, position 0..2, moderation, created_at, updated_at)`.

Adding a photo: (1) make a uuid; (2) crop 4:5, convert to JPEG or WebP (HEIC is refused), ≤ 8 MB, longest side ≤ 2048; (3) Storage upload to `photos/{uid}/{photo_id}.jpg` with `upsert: false`; (4) `photo-upload-complete`.

| Call | Returns | Errors |
| --- | --- | --- |
| `photo-upload-complete` Edge **Idem** `{"photo_id": uuid, "position": 0..5}` | `{"moderation": "approved"\|"pending"\|"rejected", "reason": null\|"no_face"\|"not_matching_selfie"\|"inappropriate"\|"too_large"\|"unsupported_format"}` | `invalid_request, not_found` 404, `rate_limited` 429 (30 a day), state errors |
| `reorder_photos(photo_ids uuid[])` all ids, new order | void | `invalid_order, no_face, not_matching_selfie` |
| `delete_photo(photo_id uuid)` | the storage path as a bare JSON string; then remove that object from Storage | `not_found, need_3_photos, no_face, not_matching_selfie` |
| `save_prompt(position int 0..2, prompt_id text, answer text)` | void | `invalid_prompt, too_short` (<10), `too_long` (>200), `contains_contact_details, contains_blocked_words` (a word of `note_review_terms`, named in the message; an answer saved again unchanged is left alone), `duplicate_prompt` |
| `submit_profile()` | `{"state"}` | `need_3_photos, pending_moderation, no_face, not_matching_selfie, need_3_prompts` |

A rejected upload is HTTP 200 with `moderation: "rejected"`, not an error.

## 4. Introductions [EXISTS]
### Shared shapes
```
Photo      {"id": uuid?, "path": string?, "locked": bool, "width": int?, "height": int?}
Person     {"id": uuid, "first_name": string, "age": int, "area": string?, "verified": bool,
            "private_photos": bool, "photo": Photo?}
PromptItem {"id": uuid, "question": string, "answer": string}
YesHint    {"target_type": "profile"|"photo"|"prompt", "target_id": uuid?,
            "prompt_question": string?, "note": string?}
MyResponse {"kind": "yes"|"pass", "target_type": yes_target?, "target_id": uuid?,
            "note": string?, "pass_reason": pass_reason?, "responded_at": ts}
Intro      {"intro_id": uuid, "source": "weekly"|"event"|"manual",
            "status": "open"|"waiting"|"mutual"|"closed"|"expired",
            "sent_at": ts, "expires_at": ts, "other": Person, "note": string?,
            "my_response": MyResponse?, "their_yes_hint": YesHint?, "date_id": uuid?}
```
`status` is from the caller's side: `open` = the caller can answer; `waiting` = caller said yes, other has not answered. `closed` = it can't go further: one of you passed, or the other person is on hold; it never says which or who. `expired` as soon as `expires_at` has passed, even before the job marks it; `other.photo` is then null. `their_yes_hint` only while `open`, when the other person said yes and flag `show_first_yes_to_other` is on; its `target_id` points into the caller's own profile and is null if that photo or answer has since changed (`prompt_question` keeps the question as it read); its `note` only once approved. Introductions with someone banned or deleted, or ended between the two (a block either way, or a P0 or P1 report either way), are not returned at all, and a member staff have suspended gets none (`suspended: true`). `is_explore` is **not** returned: it is for matching and staff review only.

A locked photo is `{"id": null, "path": null, "locked": true, "width": null, "height": null}`, one per approved photo. `Person.verified` is true for approved, active and paused members.

**What can still be seen.** A member staff have suspended can't read anyone else's profile or photos until it is lifted (`get_profile` gives `not_visible`). The same holds both ways between two members once one has blocked the other or filed a P0 or P1 report about them, whether or not the report is later dismissed. Old dates and chats remain, and their `other` card gives only what the caller may still have; its shape does not change:
- the other person blocked or reported the caller, or is banned or deleted: `first_name` is `"A member"`, `age` is the age at the introduction, `area` null, `verified` and `private_photos` false, `photo` null;
- the caller blocked or reported them, or is suspended: `area` null.

### `get_week_intros()` states approved, active, paused
```json
{"intros": [Intro], "next_drop_at": "ts?", "matching_open": true,
 "paused": false, "suspended": false, "on_hold": false,
 "last_drop": {"at": "ts", "outcome": "introduced|no_strong_match|not_in_pool"},
 "reveal": {"run_id": "uuid", "at": "ts", "intro_ids": ["uuid"]},
 "paused_until": "ts?", "pause_question": "open|checking?"}
```
`paused_until` is there while new introductions are paused, after a missed date or two cancellations in 30 days (`get_standing().pause.reason` says which). `pause_question` says whether the caller can still say they were there (`open`, with `answer_no_show`) or has and nobody has decided (`checking`).

`intros`: everything sent in the last 7 days, newest first. `next_drop_at` null while `matching_open` is false (say that the city is still filling up, never give a date); it follows `drop_weekday` and `drop_time`, and skips a week that has had its round. `last_drop` is the latest weekly drop sent in the caller's city, and null until the caller has been part of one. `reveal` covers every unopened weekly drop that still has something to answer (`run_id` is the newest); null when there is none, or once `mark_drop_seen(run_id)` was called; it drives the reveal screen once on every device. Hand-picked (`manual`) introductions have no drop, so they never appear in `reveal`. `on_hold` true: say that introductions are paused while staff check something, and offer support. `suspended` true (then `on_hold` is too): staff have suspended the account; say so and that writing to support is the way to appeal.

### `mark_drop_seen(run_id uuid)` → void. Repeatable.

### `get_standing()` signed in
What holds introductions back; every key is absent when it does not apply.
```json
{"pause": {"until": "ts", "reason": "cancellations|missed_date"},
 "new_selfie": {"id": "uuid", "reason": "yearly|photos|check|staff", "due_by": "ts",
                "waiting": false, "held": false, "refused": "string?"},
 "matching_ages": {"min": 24, "max": 35}}
```
`new_selfie` `check` covers "didn't match their profile"; nobody is told that someone said so. `waiting`: sent, staff are looking. `refused`: why the last one could not be used. `matching_ages` is there when the caller's age is outside `matching_age_range` in an open city: no weekly or event introductions.

### `get_profile(user_id uuid)`
```json
{"person": Person, "photos": [Photo], "prompts": [PromptItem],
 "basics": {"intent": "serious", "job_title": null, "company": null, "education": null,
   "height_cm": 171, "languages": ["…"], "religion": null, "diet": null, "smoking": null,
   "drinking": null, "wants_children": null},
 "intro": Intro}
```
`intro` is the latest introduction between the two; `null` for the caller's own id (used for "preview as others see it", which applies the same moderation filter and works in any onboarding state). Error `not_visible`.

### `respond_to_intro(intro_id uuid, kind text, target_type text=null, target_id uuid=null, note text=null, pass_reason text=null)`
→ `{"status": "waiting"|"mutual"|"closed", "date_id": uuid?}`. `date_id` only on `mutual`. `target_type` defaults to `profile` for a yes, with `target_id` null (the other member's id is accepted too). `photo` and `prompt` take the id of an approved photo (not locked) or answer of the other member. Errors `not_found, intro_closed` (expired, passed, withdrawn), `already_answered` (different answer than stored; repeating the same answer returns the same result), `note_too_long, contains_contact_details, invalid_target, pass_reason_required, invalid_response, suspended` (the caller is on hold). Paused members can still answer an introduction they already have. A note with a word on the review list is saved and held for staff; the yes counts at once. A mutual yes creates the date in `pending_slot` and notifies both (`intro_mutual`).

## 5. Dates [EXISTS]
### Shapes
```
Venue   {"id": uuid, "name": string, "address": string, "area": string,
         "lat": num?, "lng": num?, "first_date_menu": string?,
         "photo_url": string?}                      absolute public URL
Slot    {"slot_id": uuid, "venue": Venue, "starts_at": ts, "duration_min": int,
         "my_travel_minutes": int?, "their_travel_minutes": int?, "available": bool}
Payment {"payment_id": uuid?, "amount_paise": int, "currency": "INR",
         "status": payment_status?, "receipt_number": string?,
         "refund": {"amount_paise": int, "status": "pending"|"processed"|"failed"}?}
CancelPolicy {"can_cancel": bool, "refund_if_i_cancel_now": "full"|"none"|"not_applicable",
              "free_until": ts?}
DateCard {"date_id": uuid, "intro_id": uuid, "other": Person, "status": date_status,
  "step": "choose_slot"|"wait_for_other"|"confirm_slot"|"pay"|"wait_for_payment"|
          "no_slots_yet"|"booked"|"today"|"feedback_due"|"completed"|"no_show"|"cancelled",
  "slot": Slot?, "held_by_me": bool?, "held_until": ts?, "book_by": ts?,
  "payer": "me"|"other"|"nobody"|"first_to_pick", "payment": Payment?,
  "conversation_id": uuid?, "chat_open": bool, "unread": int,
  "cancelled_by": "me"|"other"|"venue"|"mila"|"lapsed"|"my_account"|"closed"|"unknown"|null,
  "withdrawn": {"starts_at": ts, "venue": string}?,
  "released": {"starts_at": ts, "venue": string, "how": "declined"|"took_back"|"lapsed"}?,
  "meet_again": true|null, "on_hold": true?,
  "missed": {"by": "them"|"me", "state": "asked"|"checking"|"confirmed"|"closed", "answer_by": ts?,
             "can_contest": bool, "answered": bool?, "was_there": bool?, "checked_in": bool?,
             "paused_until": ts?}?,
  "cancel_policy": CancelPolicy, "checkin": Checkin?,
  "feedback_given": bool, "created_at": ts}
Checkin {"due_at": ts, "answered_at": ts?, "answer": "all_good"|"left"|"need_help"|null}
```
**Drive every screen from `step`**; `status` is for display only. `payment` is only the caller's own.

- `cancelled_by`: `my_account`, the caller closed their account; `closed`, a block or report ended things before any time was agreed (call it a closed introduction, not a cancelled date); `unknown`, nobody is named (the other person closed their account, or a block or report ended a booked date).
- `withdrawn`: the café took back the time the date had; set while another is being chosen, until a time is held.
- `on_hold`: a report or a suspension holds one of the two back while the date is being arranged: `step` is `no_slots_yet`, `get_date_options` offers nothing, and no notice asks either to pick. Which of them is never said.
- `released`: the time that was held came free and nobody holds another: `declined` (the other said it didn't work), `took_back` (the other let go of their own pick) or `lapsed` (the hold ran out; both see it). Never shown to the one who let it go. A time that was turned down is not offered for the date again.
- `missed` comes once the date is 3 h past. `by: "them"`: the caller said the other didn't come (`step: "no_show"`; `checking` until decided, with `answer_by` while the other is asked; `closed` if staff found otherwise). `by: "me"`: said of the caller. `asked`: their answer is awaited until `answer_by` (48 h) and `step` stays `feedback_due`, also when they checked in (`checked_in`); answer with `answer_no_show`. `checking`: staff are looking. `confirmed`: a no-show was applied, `paused_until` while introductions are paused for it. With `can_contest` the caller can still answer (`answered` false). `was_there` is what they said. No penalty is applied before `answer_by` unless they say they couldn't make it; two accounts that disagree go to staff, and so does a check-in at the end of the time to answer, and a claim by someone the caller reported about that date.
- `meet_again` is `true` once both said they would meet again.

- `slot` is the time being held, booked, or (on a finished or cancelled date) the one that had been booked; otherwise `null`. `slot.available` on a card means the café hasn't cancelled it.
- `held_until`: in `wait_for_other`/`confirm_slot` when the hold ends; in `pay`/`wait_for_payment` when payment must have arrived. `held_by_me`: the caller picked this time. Both `null` when nothing is held (a hold that has just run out included).
- `book_by` is set only while choosing (`status: pending_slot`).
- `payer`: `first_to_pick` when either would have to pay and nothing is held yet. `payment` has `payment_id` and `status` `null` when the caller must pay and nothing has been created.
- `today`: the date's day in the city's time zone, or within 3 h before it, until 3 h after it starts. Then `feedback_due` (`completed` once the caller's feedback is in).
- `no_slots_yet`: no offered time can be taken now (none offered yet, all gone, or the other person can't be booked with, which is never said).
- `venue.photo_url` is `null` without a picture.
- `their_travel_minutes` is the other person's journey, rounded **up** to the next 15 minutes so that it says nothing closer about where they live. It is `null` when the two can't meet (on hold, blocked, reported, account gone) or the caller is suspended and, like `my_travel_minutes`, when a home area isn't known.
- `payment` while `status` is `pending_payment` is the open one; afterwards it is the captured or refunded one (never an abandoned attempt), with `refund` once money is going back.

### Calls
| RPC | Returns | Errors |
| --- | --- | --- |
| `get_dates()` | `{"upcoming": [DateCard], "past": [DateCard]}` (upcoming soonest first; past newest first, last 50; past dates with someone blocked, or ended by a serious report, are hidden unless money was paid) | |
| `get_date(date_id uuid)` | `DateCard` | `not_found` |
| `get_date_options(date_id uuid)` | `{"date": DateCard, "options": [Slot], "new_times_left": 0..2}` (0 to 2 options, by time). While one is held only that one has `available: true`. An option also has `busy: true` when the caller's own other date is why it can't be had | `not_found, not_open` |
| `book_date(date_id uuid, slot_id uuid)` *consented*. Safe to repeat | `{"date": DateCard, "needs_payment": bool}`; `needs_payment` true only if the caller must pay now | `not_found, not_open, not_offered, slot_taken` (also: one of the two has another date within 3 h; show `details`), `hold_expired, other_slot_held, suspended` |
| `release_slot(date_id uuid)` *consented*; holder lets go, or the other says "that time doesn't work". With nothing held it just returns the card. Money that arrives for a released time is refunded (`late_payment`), never booked. The other is told of a time turned down each time, and of times the holder takes back at most once a day for a date. Ten releases a day for each member | `DateCard` | `not_found, not_open, release_limit` |
| `request_new_times(date_id uuid)` *consented*; "neither time works", only while nobody holds a slot, twice per date; never offers a time already offered for this date | `{"date": DateCard, "options": [Slot]}` | `not_found, not_open, other_slot_held, no_more_offers, suspended` |
| `cancel_date(date_id uuid, reason text=null ≤300, expected_refund text)` pass `cancel_policy.refund_if_i_cancel_now` as `expected_refund`. Safe to repeat | `{"date": DateCard, "refund": "full"\|"none"\|"not_applicable"}` | `not_found, not_open` (already over or cancelled by someone else), `too_late` (already started), `refund_changed` (the six-hour line passed while reading: reload and ask again), `too_long` |
| `cancel_warning(date_id uuid)` what cancelling would cost the caller, shown before they confirm. `counts`: the date has an agreed time; `late`: less than 6 h ahead, takes 0.15 off reliability; `pauses`: it is their second in 30 days, so introductions pause for a week | `{"counts": bool, "late": bool, "pauses": bool}` | `not_found` |

Flow: `choose_slot` → first person books → they see `wait_for_other`, the other sees `confirm_slot` with `held_until` (up to 24 h) → the other calls `book_date` with the same slot → `booked`, or `pay` for the payer and `wait_for_payment` for the other (2 h) → `booked`. A lapse returns both to `choose_slot` with fresh times until `book_by` (72 h after the mutual yes), then `cancelled` with `cancelled_by: "lapsed"`. `no_slots_yet`: say that times are being arranged and a notification will follow. If a café cancels a time, the date goes back to choosing (`date_changed`), with 72 h again and a full refund of anything paid. Times offered are 24 h to 7 days ahead (one weekend daytime and one weekday evening where possible) and stay bookable until 13 h before; an offer reserves nothing, so `slot_taken` can follow. The server's clock runs every minute.

### Direct reads [EXISTS]
`venues` and `venue_slots` rows of the caller's own world (active cafés only); `dates` columns `id, intro_id, slot_id, offered_slot_ids, held_by, held_until, status, payer_id, cancelled_by, cancelled_at, created_at, updated_at` of the caller's dates. Screens should use the calls above.

### Payment [EXISTS]
- **`payments-create-order`** Edge `{"date_id": uuid}` → `{"payment_id": uuid, "order_id": string, "amount_paise": int, "currency": "INR", "key_id": string, "name": "Mila", "description": "Date pass, Saturday 8 PM", "prefill": {"contact": string, "email": string?}, "pay_by": ts}`. Errors: 400 `nothing_to_pay, already_paid, hold_expired, not_found, invalid_request`, 403 `not_payer` (also `account_closed`), 401 `not_signed_in`, 503 `payments_unavailable`. Pass `order_id`, `key_id`, amount and prefill to `razorpay_flutter`.
- **`get_receipt(payment_id uuid)`** one of the caller's own payments that has a receipt number, in any account state → `{"payment_id", "receipt_number", "tax_invoice": bool, "paid_at", "amount_paise", "currency", "status", "method"?: "upi"|"card"|..., "reference"?: Razorpay's payment id, "purpose", "starts_at"?, "venue"?: Venue, "event_title"?, "seller": {"name", "address", "gstin"}, "gst_rate_bps"?, "taxable_paise"?, "gst_paise"?, "refunds": [{"amount_paise", "status", "at"}]}`. Seller name and address are the `legal_entity_name` and `legal_entity_address` settings (a `mila` install writes them from `LEGAL_ENTITY_*`; elsewhere empty until the owner fills them); GSTIN and rate are those in force when the money was taken. Errors: `not_found`.
- Repeating the call while the order is open returns the same `payment_id` and `order_id`, so no `Idempotency-Key` is needed; one sent is ignored.
- `hold_expired`: the time was let go before payment arrived (also when money arrived late and is on its way back). Reload the date. A hold that only ran out can still be paid for while the time is free; one a member released can't.
- After checkout returns, **success or failure proves nothing**: poll `get_date` every 2 s for 30 s until `step` leaves `pay`, then say that the payment is still being confirmed and a notification will follow. Nothing is booked on the phone's word; the signed webhook or the 5-minute reconciliation does it.
- When `date_pass.enabled` is false, `payer` is always `nobody` and nothing about money may be shown.
- Money that arrives when the date can no longer be booked, or a second time, is refunded in full without anyone asking. A receipt goes by email when the payer has one.
- Own history: table `payments(id, user_id, date_id?, event_id?, purpose, amount_paise, status, invoice_number?, created_at, updated_at)`, `refunds(id, payment_id, amount_paise, status, created_at)` [EXISTS]. Why money went back is not readable here: one reason, "safety", would tell a reported member why a date ended.

**Server side** (nothing for a client to call): `razorpay-webhook` (signature `X-Razorpay-Signature` over the raw body; each `x-razorpay-event-id` is stored once, without the payer's details), `payments-reconcile` (every 5 minutes: asks Razorpay about orders older than 3 minutes and refunds older than 15) and `refunds-send` (every minute; one refund is never sent twice, because a retry first looks for it by our id). The webhook to set in the Razorpay dashboard is `{functions_url}/razorpay-webhook` with events `payment.authorized, payment.captured, payment.failed, order.paid, refund.created, refund.processed, refund.failed`. A refund made in the dashboard is recorded as `support` when its webhook arrives.

## 6. Chat [EXISTS]
`Message {"id": uuid, "conversation_id": uuid, "sender_id": uuid, "body": string, "created_at": ts, "tip": "never_send_money"?}` (`tip` is `null` except on a flagged message you received).

A conversation is made when a date is booked (`DateCard.conversation_id`, `chat_open`, `unread`). It closes 7 days after the date (`closes_at`; 30 more, once, as soon as both have said `meet_again = yes`), at once if the date is cancelled, and stays open with `closes_at: null` while a café cancellation is being re-booked. Closed chats stay readable until `read_only_until` (30 days), then the messages are erased.

| RPC | Returns | Errors |
| --- | --- | --- |
| `get_conversation(conversation_id uuid)` | `{"id", "date_id", "other": Person, "is_open": bool, "closes_at": ts?, "closed_at": ts?, "read_only_until": ts?}`; `is_open` false means sending gives `chat_closed` (closed, blocked, or an account that can't send), which is never explained | `not_found` |
| `get_messages(conversation_id uuid, before ts=null, page_size int=50 ≤100)` pass the last row's `created_at` as `before`; a page can hold a few more when rows share one instant | `Message[]` newest first | `not_found` |
| `send_message(id uuid, conversation_id uuid, body text 1..1000)` *consented*; the body is trimmed | `Message`; same `id` again returns the stored one | `chat_closed, rate_limited` (30/min, 200/day), `invalid_message, not_found` |
| `mark_read(conversation_id uuid)` | void; for the unread badge only, never shown to the other person. Also drops a push not yet sent | `not_found` |

Make the `id` on the phone and keep it in the outbox until the row returns. A held message looks exactly like a sent one to its sender: there is no "delivered" state (`delivered_at`, `flagged` and `held` are not readable). One push per chat waits at a time (`new_message`, never with the text); on the day of the date it ignores quiet hours.

**Scan**: every message is checked on the server for links, phone numbers, email and UPI ids, requests for money and, in the first day, other chat apps. A match shows the recipient `tip`. A request for money together with somewhere to send it (or to go) is held for staff review; if refused it is never delivered, and a third refusal in 30 days opens a P1 `scam` report.

### Realtime
Join one channel per signed-in member, `member:{user_id}`, as a **private** channel. It carries broadcast events the database sends as it writes (0320); nothing is read from tables' change feeds. Only that member may join it, and no client can send on it.

| Event | Payload | What to do |
| --- | --- | --- |
| `message` | `id, conversation_id, sender_id, body, created_at` | Merge by `id` into that conversation, sort by `created_at, id`. It carries no `tip`, so after one from the other person re-read with `get_messages` to get the warning. A held message goes to its sender only; released, to the other person |
| `introductions` | nothing | Read the week again |
| `dates` | nothing | Read the dates again |

On reconnect or app resume always read again: Realtime does not replay. A banned or deleted member is sent nothing.

Limits: 20 channels on one connection, so remove a channel when its screen closes. In production the server closes a connection after 30 minutes (the client library reconnects by itself; refetch then), and one network address may open 120 connections a minute and 600 in half an hour (HTTP 429 after that).

## 7. Safety and feedback [EXISTS]
| RPC | Returns | Errors |
| --- | --- | --- |
| `checkin(date_id uuid, answer 'all_good'\|'left'\|'need_help')`; `left` = "I've left and I'm fine" | `{"checkin": Checkin, "emergency_number": "112"}`; `need_help` may follow any answer and works at any time once a date is booked (also until 12 h after the start of one since cancelled); the other answers from the start to 12 h after, and `all_good` at any time while help the caller asked for is still open (it stays open for staff) | `not_found, invalid_answer, not_today` |
| `create_share_link(date_id uuid)` booked dates, until 12 h after the start | `{"url": "{site_url}/s/{token}", "expires_at": ts}` (start + 12 h); returns the live link if there is one | `not_found, not_open` (also while `site_url` is unset) |
| `revoke_share_link(date_id uuid)` | void | `not_found` |
| `submit_feedback(date_id uuid, other_showed_up bool, meet_again 'yes'\|'not_sure'\|'no'?, matched_profile 'yes'\|'mostly'\|'no'?, felt_safe bool?, comment text? ≤500)` from 3 h after the start, for 14 days | `{"both_yes": bool?}`: `true` only if both said yes, `null` until both answered, never `false` | `not_found` (also a cancelled date), `too_early, too_late, already_submitted, too_long, incomplete` (the three answers are needed when `other_showed_up` is true) |
| `answer_no_show(date_id uuid, was_there bool, note text? ≤500)` the one said not to have come, once, for 14 days or until `answer_by` if that is later (`submit_feedback` too). `false` settles it: the penalty applies at once, also where staff had it. `true` sends it to staff, and nothing is applied that wasn't already. The other person never sees the note | `DateCard` | `not_found, incomplete, not_asked, already_submitted, already_decided, too_late, too_long` |
| `report_user(reported_id uuid, context_type text, context_id uuid?, category text, details text? ≤1000, also_block bool=true)`; `context_id` belongs to `context_type` (profile: their id; intro; chat: conversation or message; date; event) or is null | `{"report_id": uuid, "reference": "R-1A2B3C4D", "added": bool}`; with `context_type: "feedback"` and a report about that date still open (feedback that said "not safe" makes one), the words are added to it and `added` is true | `rate_limited` (10/day), `not_visible, invalid_category, too_long` |
| `block_user(blocked_id uuid)` repeatable | void; closes introduction and chat, cancels a date that hasn't started (the caller's own refund follows the six-hour rule) | `not_visible` |
| `list_blocks()` | `[{"id", "first_name", "blocked_at"}]` | |
| `unblock_user(blocked_id uuid)` | void; never brings anything back | |
| `get_shared_date(token text)` **anon** (web page `/s/{token}` only) | `{"first_name", "venue_name", "venue_address", "starts_at", "duration_min", "checkin": "not_due"\|"waiting"\|"all_good"\|"left"\|"following_up"\|"reached"\|"not_reached", "expires_at"}` or `null` (expired, revoked, cancelled, unknown: web answers 404) | |

After blocking or reporting, drop the person from local caches. The report screen always shows 112 first.

**Check-ins** are made when a date is booked, due 45 minutes after the start (`DateCard.checkin`). Unanswered: a `checkin_due` push when due; at +10 minutes a `checkin_followup` push **and** text message; at +30 an urgent item for staff and the on-call alert. `need_help` does this at once; a later `all_good` does not close it. Help asked for outside the day's window is kept apart, so the check-in still runs on the day; `DateCard.checkin` shows such a request until staff close it. The other person is never told. If the server's clock was stopped for 6 hours or more, overdue ones become quiet P1 items.

**Reports**: `underage`, and `safety` about someone with a date under way, are P0 (15 minutes); other `safety`, `harassment`, `scam`, `fake` are P1 (4 working hours, 08:00–23:00 IST); the rest P2 (48 h). A P0 or P1 report puts the reported member on hold and ends contact between the two (refunds in full to both): from then on neither sees the other's profile or photos, with or without `also_block`. If that refunds a reporter whom cancelling would not have (a paid date less than 6 hours away), safety staff also get a `late_refund` alert naming the report. Their dates with others stay and staff are alerted. A P2 report with `also_block: false` changes nothing between them. The reported member is never told who reported: a cancelled date reads `cancelled_by: "unknown"`, or `"other"` after a plain block.

**No-shows**: `other_showed_up: false` waits 48 h from the start. If the other person said anything about the date, checked in `all_good`/`left`, or reported the caller about it (on the date or its feedback, or at any time since it began), it goes to staff and nothing is applied; otherwise they are paused from booking for 14 days and the caller's date pass is refunded.

`felt_safe: false` blocks the other person and files a P1 report.

## 8. Events [EXISTS]
```
Event {"event_id": uuid, "title": string, "description": string?, "image_url": string?,
  "host": string, "venue": Venue?, "starts_at": ts, "ends_at": ts, "age_min": int?, "age_max": int?,
  "price_paise": int, "capacity": int, "going": int, "spots_left": int, "cancelled": bool,
  "my_rsvp": {"status": "going"|"waitlisted"|"cancelled", "ticket_code": string?, "checked_in": bool}?,
  "picks": {"open": bool, "closes_at": ts, "submitted": int}?,
  "room": bool?, "taking_names": bool?}
```
`taking_names` false: nobody can reserve or join the waiting list, whatever the places (its café closed that day, or the host is not live). `room` and it are absent on a cancelled event.

Tickets are paid at the door in v1: `price_paise > 0` is shown with a note that the money is paid at the venue. `ticket_code` (12 characters, case matters) only when `going` on an event that isn't cancelled; draw it as a QR of the bare code. `image_url` is an absolute public URL. `picks` is `null` unless the caller checked in. `spots_left` is free places, not a promise: the balance rule may still put the caller on the waiting list. There are no counts by gender anywhere.

| RPC | Returns | Errors |
| --- | --- | --- |
| `list_events()` states approved, active, paused | `{"upcoming": [Event], "past": [Event]}`. Upcoming: the caller's city, approved, not ended or cancelled, and their age group (or one they have a place or waiting-list spot in). Past: those they checked in to, 60 days | |
| `get_event(event_id uuid)` also a cancelled or finished one the caller had a place at | `Event` | `not_found` |
| `rsvp_event(event_id uuid, going bool)` safe to repeat. `going: false` gives the place up | `Event`; full or balance reached → `waitlisted`, not an error | `not_found` (also cancelled, or not taking names), `not_eligible` (on hold, paused, not yet approved; show `details`), `age_out_of_range, too_late` (started), `consent_required` |
| `get_event_people(event_id uuid)` checked-in callers, while picks are open | `[{"person": Person, "picked": bool}]`: others who checked in; blocked pairs, and anyone on hold or paused, are left out | `not_attended, picks_closed` (not yet open, or over; show `details`), `suspended, not_eligible` (paused) |
| `submit_event_picks(event_id uuid, picked_ids uuid[])` replaces earlier picks; `[]` clears | `{"saved": int}` | `not_attended, picks_closed, invalid_pick, suspended, not_eligible, consent_required` |

- **Waiting list**: with a target share set, neither women nor men may take the places the other side is owed, until 24 h before the start; nonbinary members need only a free place. A freed place goes to the first on the list who fits, who gets `event_spot`.
- **Picks** open when the event ends and close 48 hours later. Mutual picks become introductions (`event_match`) within an hour of closing; the app never says who picked whom.
- **Pictures**: while picks are open, two people who both checked in can read each other's profile (`get_profile`) and photos (signed URLs work), whatever the city's "hidden until mutual" setting. `private_photos` stay locked.
- **A cancelled event** reads `cancelled: true`, `my_rsvp.status: "cancelled"`; guests get `event_cancelled`.
- **A changed event**: when an approved change moves the time, place or price, guests going or waiting get `event_changed` (by the next morning if it lands in quiet hours, at once when the event is under 12 hours away).
- A safety report from an event (context `event`, P0 or P1) hides that host's events from people without a place until staff close it.

**While a new notice waits** (`get_onboarding` answers `/consent` to someone past their identity check) nothing that keeps a member safe asks for it: `get_dates`, `get_date`, `checkin`, `create_share_link`, `revoke_share_link`, `report_user`, `block_user`, `list_blocks`, `contact_support`, `get_support_threads`, `get_notifications`, `register_device` and `safety_people()`. The last lists whom there is to report: `[{"user_id", "first_name", "context_type": "date"|"intro"|"event", "context_id", "at"}]`, newest first, one row each, those the caller blocked left out.

**A member who has not agreed** to the notice in force, asked again or new, is in no weekly pool, event round or hand-picked introduction (`admin_create_intro` answers `invalid_pair`), and nothing of theirs goes to an AI provider: written answers wait to be embedded, no note is written about them and a chat they are in is not sent for the optional check. They can still use `export-my-data`, `export-download`, `delete-my-account` and `get_export`; the app keeps them at `/account/data` and `/account/delete`. They are told with `notice_changed` (below). `notice_changes()` → `[string]`, plain sentences on what the notice says now that it didn't when they last agreed; `[]` for someone who never agreed or has agreed to this one.

## 9. You: settings, notifications, privacy
| Call | Returns | Errors |
| --- | --- | --- |
| `set_pause(paused bool)` [EXISTS] | `{"state"}` | `suspended` (a member staff suspended can't resume) |
| `register_device(fcm_token text 20..4096, platform 'ios'\|'android', app_version text?)` [EXISTS] after sign-in and on token refresh | void | `invalid_device` |
| `unregister_device(fcm_token text)` [EXISTS] call **before** sign-out. Only removes the caller's own token | void | |
| `get_notifications(before ts=null, page_size int=30)` [EXISTS] newest first. A notice is listed when it happens, even in quiet hours; `at` is that time. For the next page pass the last row's `at` as `before`. `page_size` 1 to 100; a page can hold a few more when several rows share one instant | `[{"id": uuid, "kind": string, "title": string, "body": string, "route": string, "at": ts, "read": bool}]` | |
| `mark_notifications_read(ids uuid[]=null)` null = all [EXISTS] | `{"unread": int}` | |
| `notification_settings` table, own row (every member has one): `select`, and `update` of `reminders bool, events bool` [EXISTS] | | |
| `get_consents()` [EXISTS] | `[{"purpose", "granted", "notice_version", "at"}]`, the latest answer for each purpose | |
| `set_consent(purpose text, granted bool)` [EXISTS] analytics, marketing, research | void | `use_delete` for core_service, `invalid_purpose` |
| `export-my-data` Edge [EXISTS] `{}` | `{"request_id": uuid, "status": "pending"}`; usually ready within minutes, then an `export_ready` notification | `request_pending` 409, `rate_limited` 429 (one a day), `account_closed` 403, `not_found` 404 |
| `my_email()` members | `{"email": string?, "pending": string?, "available": bool}`: the address mail goes to, one waiting for its code, and whether the server can send email at all | `not_signed_in, account_closed` |
| `start_email(email text)` consented | `{"confirmed": bool}`: false means a six-digit code was mailed to it (30 minutes); true that it is the member's already | `invalid_email, email_unavailable, rate_limited` (5 an hour per account, 5 a day per address), `consent_required` |
| `confirm_email(code text)` consented | `{"email"}` | 400 `code_invalid, code_expired`; 429 `too_many_tries` (5 wrong codes) |
| `remove_email()` | void | |
| `get_export()` [EXISTS] the latest request | `null` or `{"request_id","status":"pending"\|"processing"\|"done"\|"failed","requested_at","expires_at"?}`; `expires_at` is absent until `done`, 7 days after it | |
| `export-download` Edge [EXISTS] `{"request_id"}` | `{"url": string}`, a readable page named `mila-data.html` with the photos in it and the same data as JSON inside, link valid 10 min; open in the browser or share sheet. This is how it works without an email provider | `not_ready` 409, `not_found` 404 |
| `delete-my-account` Edge [EXISTS] `{"confirm": "DELETE", "even_with_date": bool}` | `{"hard_delete_on": date}`; sessions end at once; repeatable | `active_date_soon` 409: ask, then send `even_with_date: true`; `account_closed` 403 (banned: write to support), `not_allowed` 403 (also has a staff role), `not_found` 404, `invalid_request` |
| `restore_my_account()` [EXISTS] deleted accounts only | `{"state"}`; closed introductions, dates and chats stay closed | `not_deleted, too_late` (erasure has started) |
| `contact_support(topic 'help'\|'payment'\|'safety'\|'grievance'\|'privacy', message text 10..2000)` [EXISTS] | `{"reference": "ML-XXXXXX"}`; allowed for banned and deleted accounts too | `invalid_value` (topic), `too_short, too_long, rate_limited` (5 a day), `not_found` |
| `get_support_threads()` the caller's own messages, the one that moved last first (50 at most) | `[{"reference","topic","status": "open"\|"closed","created_at","messages":[{"from": "you"\|"mila","body","at"}]}]`; the first message is the one they sent | `not_signed_in` |
| `reply_support(reference text, body text 1..2000)` adds to a thread and puts it back in the staff queue, also a closed one | the thread, shaped as above | `not_found, too_short, too_long, rate_limited` (10 a day), `not_signed_in` |

**Email**: an address is used only once confirmed. It gets date-pass receipts, staff answers to support messages, word that a data copy is ready (the copy itself is not attached: it holds chats and identity details) and the inactivity warnings. A signed-in member can't write `private_details.email` directly (`email_unconfirmed`); a closed (banned) account still does, to say where its appeal is answered.

**Deleting**: the account closes at once (introductions, dates and chats close, the other person's date pass is refunded, the caller's own follows the six-hour rule, event places are given up) and is erased after `hard_delete_after_days` (30): photos, selfie and copies removed, the sign-in account deleted. Kept, without the name: payments, refunds and receipts, reports about the person and their evidence, blocks and a suspension still in force (each as a keyed hash of the number for 12 months, so both survive signing up again). An erasure waits while a safety case about the person is open, or a date of theirs is in its check-in hours (an hour before its start until 12 hours after). Accounts unused for `inactivity_erase_months` are warned twice (push, text, and email if there is an address) and then erased the same way.

**The copy** holds what the member gave and what was worked out about them; other people appear only as far as the member already saw them. It includes what a café said about whether they came (`cafe_record`).

### Push [EXISTS]
Data keys, all strings: `kind`, `route`, `notification_id`; `notification.title/body` is set by the server. Tapping opens `route`; validate it against the route table. Text never includes message bodies or the other person's note. A check-in push carries the Android tag and `apns-collapse-id` `checkin:{date_id}`, a chat one `chat:{conversation_id}`, so each replaces the last.

The list (`get_notifications`) is the other copy of every push, and the only copy while Firebase isn't configured; there is no realtime channel for it. The `notifications` table itself can't be read or written by clients. Turning a category off stops its pushes; the rows still appear in the list. Quiet hours (22:00 to 08:00 IST) hold pushes and texts, never the list, for everything except safety check-ins and messages the server marks urgent. Some kinds that must not be missed are sent by SMS when no push gets through.

| kind | route | Opt-out |
| --- | --- | --- |
| `verified`, `verification_failed`, `profile_approved`, `profile_changes` | `/onboarding/basics`, `/onboarding/verify`, `/intros`, `/onboarding/review` (reload `get_onboarding` first and let it redirect) | no |
| `photo_rejected`, `prompt_rejected` | `/you/edit` | no |
| `waitlist_admitted` | `/onboarding/verify` | no |
| `weekly_drop`, `event_match` | `/intros` | no |
| `no_strong_match`, `musts_too_narrow` (in-app only) | `/intros`, `/you/preferences` | no |
| `intro_reminder` | `/intros/{introId}` | reminders |
| `intro_mutual` | `/dates/book/{introId}` | no |
| `slot_held`, `slot_released`, `booking_lapsed`, `slots_ready`, `payment_due` (the other confirmed; the caller has to pay) | `/dates/book/{introId}` | no |
| `booking_expired` (the 72 h ran out) | `/dates/{dateId}` | no |
| `date_booked`, `date_changed`, `date_cancelled`, `payment_refunded` | `/dates/{dateId}` | no |
| `date_reminder` | `/dates/{dateId}` | reminders |
| `plans_closed` (a block or report before any time was agreed) | `/intros` | no |
| `checkin_due`, `checkin_followup` | `/dates/{dateId}/today` | never |
| `feedback_due` | `/dates/{dateId}/feedback` | reminders |
| `no_show_claim` (the other says the caller didn't come: answer) | `/dates/{dateId}/feedback` | no |
| `no_show_checking`, `no_show_penalty`, `no_show_confirmed` (to the one who waited), `meet_again` | `/dates/{dateId}` | no |
| `call_missed` (staff rang for the identity check) | `/onboarding/verify` | no |
| `new_message` (collapsed per chat; not in the list) | `/dates/{dateId}/chat` | no |
| `event_reminder`, `event_spot`, `event_changed`, `picks_open` | `/events/{eventId}`, `/events/{eventId}/picks` | events |
| `event_cancelled` (by SMS when push can't arrive) | `/events/{eventId}` | no |
| `paused_for_inactivity` | `/you` | no |
| `report_update`, `staff_message`, `account_erase_notice` | `/you/updates` | no |
| `account_suspended`, `account_restored` | `/you/help`, `/intros` | no |
| `export_ready` | `/you/privacy` | no |
| `notice_changed` (once for each version, to a member whose agreement is to another; reload `get_onboarding` first) | `/consent` | no |
| `breach_notice` (an owner's notice of a breach: the whole message is the body) | `/you/updates` | no |

A route whose id the server doesn't have becomes `/you/updates`.

A `breach_notice` is not held by quiet hours or switched off by any setting. It goes as a push, as
a text to every member it names (its own template, fixed words, no variables), and by email where
there is an address, 15 a minute.

A member with no device registered for push gets a text as well for the notices that need them.
No text says who it is about, and each kind is its own template (the runbook has the wording):

| text | stands in for | variables | how often |
| --- | --- | --- | --- |
| `intro_waiting` | `weekly_drop`, `event_match`; `intro_reminder` | none | once a day, and once for the reminder |
| `message_waiting` | `new_message`; `staff_message`, `report_update` | none | chat: once a day a chat, and again after one dropped as read; on the day of the date see below. From staff: each time (one still waiting to go covers the next) |
| `pick_time` | `intro_mutual`, `slots_ready`; `booking_lapsed` | none | a match an hour; a time that fell through has its own, each time |
| `date_changed` | `slot_released` (also the fallback of a café's `date_changed` push) | `time` ("Saturday 26 Dec 11 AM") | every one; one still waiting takes the newest |
| `booking_due` | `slot_held`, `payment_due` | `deadline` ("today 8 PM") | at once, also in quiet hours |
| `date_set` | `date_booked`, `date_reminder` | `time`, `place` | the reminder two hours before also goes in quiet hours |
| `date_answer` | `no_show_claim` | `deadline` | once each |
| `date_review` | `feedback_due` | none | once each |
| `checkin_due` | `checkin_due` | none | when it is due, also in quiet hours; dropped once answered. The follow-up 10 minutes later goes by text to everyone |
| `call_missed` | `call_missed` | none | once in six hours |
| `action_needed` | `profile_changes`, `photo_rejected`, `prompt_rejected`, `paused_for_inactivity`, `event_spot`, `event_changed`, `picks_open`, `account_suspended`, `account_restored`, `booking_expired`, `plans_closed`, `export_ready`, `meet_again`, `no_show_penalty`, `no_show_checking`, `notice_changed` | none | see below |

Nothing that needs the member, has a deadline or changes a date is folded into an earlier or
unrelated text. One text stands for more only while it is waiting to go, or for an hour after and,
for `action_needed` and `date_answer`, only while what it was about is unread. The thing is a match
or a date, or the kind of notice and its event (photos and answers taken down count as one). On the
day of a date (and until 6 h after it starts) each new chat message is texted, unless one is waiting
or went in the last 30 minutes and the chat has not been opened since. A waiting text whose matter
is dealt with is dropped (read in Updates, the time picked, the booking finished, the feedback
given, the event called off). Times in texts say "today" and "tomorrow". The acknowledgement of a
support message is not texted. Settings and quiet hours apply. Critical notices go by text whenever
a push can't arrive; `date_changed` carries `time`, the time that is off, and `date_cancelled` the
time of the cancelled date.

Screen `/dates/book/{introId}` needs the date: read it from `get_profile`/`get_week_intros` (`date_id`).

## 10. Partner web (partner session; every call checks `current_partner_id()`) [EXISTS]
Without a partner account, or with the partner switched off, every call answers `not_allowed`.
| RPC | Returns | Errors |
| --- | --- | --- |
| `partner_dashboard()` | `{"partner": {"id","name","kind","city_code","share_bps","share_months","vetted": bool,"on_hold": bool,"events_visible": bool}, "month": {"members_brought","verified","passes","share_paise"}, "all_time": {same}, "referral": {"code","url"?}?, "upcoming": [PartnerEvent]}`. The month is the calendar month in India. `url` is `null` until `site_url` is set. `events_visible` false means members can't see this host's events: `vetted` false (vetting unfinished) or `on_hold` true. Never say why something is on hold | `not_allowed` |
| `partner_events_list()` latest start first | `[PartnerEvent]` = `{"event_id","title","description"?,"image_path"?,"starts_at","ends_at","venue_id"?,"venue_name"?,"capacity","age_min"?,"age_max"?,"target_women_share"?,"price_paise","status":"draft"\|"waiting_approval"\|"live"\|"past"\|"cancelled","review_note"?,"counts":{"going","waitlisted","checked_in","women"?,"men"?,"nonbinary"?},"picks":{"made","mutual"?}?,"change":Change?}`, `Change` = `{"status":"draft"\|"waiting_approval","title","description"?,"image_path"?,"starts_at","ends_at","venue_id","venue_name","capacity","age_min"?,"age_max"?,"target_women_share"?,"price_paise"}`: the change to a live event that is being written or waits for approval, else `null`. `women`, `men`, `nonbinary` are `null` below 5 going; `picks` is `null` until they close and `mutual` is `null` when fewer than 5 checked in | `not_allowed` |
| `partner_event_save(event jsonb, submit bool=false)`; without `event_id` creates, with it changes only the keys sent. Keys: `title` 3..80, `description` ≤2000, `starts_at`, `ends_at` (with an offset; in the future, ≤180 days ahead, ≤24 h long), `venue_id` (an active café of the partner's city, from the `venues` table; needed to submit), `capacity` 2..1000, `age_min`, `age_max` 18..99, `target_women_share` 0..1 (left out: 0.5; `null`: no balance rule), `price_paise` 0..1000000, `image_path`. While `draft` or `waiting_approval`, `submit: false` takes it back to draft. A `live` event can be changed until it starts: members keep seeing the approved version and the edits are held in `change` until a reviewer approves them (`submit: true` sends them, `false` keeps or takes back a draft, `review_note` says why one was refused, saving the live values again drops it). Only raising `capacity` needs no approval: while no change is being held, it applies at once and moves the waiting list up; otherwise it waits with the rest of the change. `capacity` can't go below the number going. At most 20 unapproved coming events (`invalid_event`, `hint` `[]`, show `details`) | `PartnerEvent` | `invalid_event` (`hint` = JSON array of fields), `not_editable` (cancelled, already started once approved, or not yours), `contains_contact_details, not_allowed` |
| `partner_event_cancel(event_id uuid, reason text 3..300)` until it ends | void; guests are told, the event's codes stop working | `not_editable, invalid_event` (reason), `not_allowed` |
| `partner_guest_list(event_id uuid)` | `[{"guest_ref","first_name","initial"?,"verified": bool,"status": "going"\|"waitlisted","checked_in_at": ts?}]`; `initial` is the surname's from the ID, else `null`; no user ids, no gender per person | `not_found, not_allowed` |
| `partner_check_in(event_id uuid, ticket_code text)` | `{"first_name","initial"?,"checked_in_at","already": bool}` | `ticket_invalid` (also someone on hold or waiting), `wrong_event` (another of your events), `not_open` (from 2 h before to the end, approved events only), `not_found, not_allowed` |
| `partner_check_in_guest(event_id uuid, guest_ref text)` for a flat or forgotten phone: pick the guest from the list | as `partner_check_in`; noted in the audit log | `not_found, not_open, ticket_invalid, not_allowed` |
| `partner_codes_list()` / `partner_code_create(code text=null, event_id uuid=null, max_uses int=null 1..100000, label text=null ≤40)` | `[{"code","event_id"?,"uses","max_uses"?,"is_active","url"?,"label"?,"can_switch_on"?}]` / one. `url` is `{site_url}/p/{code}`, or `/e/{code}` for an event. A chosen code is 4..20 letters and digits (spaces and dashes are dropped); `label` is the host's own name for it; at most 100 per partner | `code_taken, invalid_code, invalid_limit, invalid_label, invalid_event, too_many_codes, not_allowed` |
| `partner_code_set_active(code text, active boolean)` switches one of the host's codes off, or back on | the code, as above | `not_found, code_stopped` (stopped because its event was cancelled), `not_allowed` |
| `partner_dates()` first dates at the partner's cafés | `{"venues":[{"name","menu"?}],"times":[{"slot_id","venue","starts_at","booked":[[first name, first name]],"being_booked": int}]}`: times for the next three weeks, nothing else about anyone | `not_allowed` |
| `partner_slot_cancel(slot_id uuid, reason text 5..500)` the café can't host that time: as `admin_slot_cancel`, and staff get an alert | `{"dates_moved": int}` | `reason_required, not_found, too_late` (started), `not_allowed` |
| `partner_days_close(first_day date, last_day date, reason text 5..500)` every time not yet started on those Indian dates, at most 31 days from today: as `partner_slot_cancel` for each, with one alert. Another host's event on those days takes no new names (nor does anyone move up), its host is mailed and staff are alerted; nothing is cancelled. The days are kept: another host's event sent in or moved onto one later is held the same way, and is not approved until staff record the café's yes. A new venue or start on the event looks at it afresh | `{"times": int, "dates_moved": int, "events"?: int}` | `reason_required, invalid_days` |
| `partner_days_preview(first_day date, last_day date)` what closing those days would take, without closing anything; the website shows it before `partner_days_close` | `{"times": int, "booked": int, "being_booked": int, "events"?: [{"event_id","title","host","venue","starts_at","ends_at","own": bool}]}` | `invalid_days` |
| `partner_place_events()` other hosts' approved events to come at the caller's places. The place is also mailed when one is listed, moved or called off | `[{"event_id","title","host","venue","starts_at","ends_at","capacity","venue_shut": bool}]` | |
| `partner_attendance()` first dates at the partner's cafés that started in the last 14 days and were not called off beforehand | `[{"date_id","venue","starts_at","people":[{"first_name","came": bool?}]}]`, latest first; two people, in the order the next call takes them; `came` null = not said | `not_allowed` |
| `partner_attendance_set(date_id uuid, first_came bool=null, second_came bool=null)` whether each came; null takes an answer back. It penalises nobody: safety staff read it | void | `not_found` (not this partner's, not started, or over 14 days ago), `not_allowed` |
| `partner_ledger_list(month date=null)` any day of the month; `null` = this month | `{"months":[{"month","total_paise"}],"lines":[{"id","at","kind":"share"\|"reversal","amount_paise"}]}`: all months with totals, the lines of one | `not_allowed` |

A café is mailed when a first date there is booked or cancelled: two first names, the time, the fixed menu and, for a partner's café, a link to `/partner/dates`. The mail goes to the café's `contact_email`, else to its partner's addresses; with neither, staff get a `cafe_not_told` alert.

Event pictures: upload after the first save to Storage `event-assets/{event_id}/{uuid}.jpg` (JPEG, PNG or WebP, ≤ 8 MB, public bucket, only the host, until a live event starts, no overwrite), then save `image_path` = `{event_id}/{uuid}.jpg`. Show it with the bucket's public URL. Pictures that no event shows or is waiting to show are removed a day after upload.

## 11. Staff web
Every call checks the role in brackets and returns `not_allowed` otherwise.
```
SafetyItem = {"item": "report"|"checkin", "id", "priority": "p0"|"p1"|"p2", "category", "opened_at",
  "respond_by", "overdue": bool, "status": "open"|"in_review"|"resolved"|"actioned"|"dismissed",
  "assigned_to": uuid?, "reporter": {"id","first_name","phone_e164"}?,
  "reported": {"id","first_name","open_reports"}?,
  "date": {"date_id","venue_name","venue_address","starts_at","share_link_active",
           "other": {"id","first_name"}?}?,
  "details": string?}
```
A `checkin` item's `category` is `missed`, `need_help` or `missed_offline`, its `reporter` is the member to phone and `reported` is null. A moderation item of type `profile` may carry `reason` `did_not_match_photos` (two dates said so) or `similar_to_banned` (same name and birthday as a banned member); rejecting one asks the member to change the profile. A profile waiting for review carries `name_mismatch` in its `flags` when the ID's name doesn't start with the first name given. When `staff_mfa_required` is on, or the person has a confirmed authenticator of their own, all of them (and staff table reads) also need an `aal2` session: without it `is_staff` is false. Staff can still read their own `staff_roles` rows, so the web can tell them apart from a member and send them to `/admin/mfa` (GoTrue TOTP enrol/challenge/verify). Switching the setting on needs the owner's own session to be `aal2` (`mfa_needed`), so it can't lock everyone out; a colleague who lost their authenticator is reset with `admin_staff_mfa_reset`.

**Wrong two-step codes** are limited for each account by Auth's MFA verification attempt hook (`hook_mfa_verification_attempt`, switched on in `supabase/config.toml` and `deploy/compose.yml`): 5 wrong codes in 15 minutes, or 20 in a day. The attempt that reaches the limit, and every one after it until enough are that old, right or wrong, gets 403 `mfa_verification_rejected`, and Auth ends the person's sessions. A staff account that locks raises a P0 alert (`mfa_locked`).

**Staff sessions** stop counting as staff 12 hours after sign-in, however often the token was refreshed, and at once when the session is signed out: `is_staff` is false and `staff_session_current()` says which it is. The web then sends the person to `/login?status=expired`. A token without a `session_id` claim (server calls, database tests) is not limited.

Staff and partners sign in by email at `/login`; only invited addresses get an account. A link, asked for or in an invitation, is `{site_url}/auth/confirm?token_hash=…&type=magiclink` and works on any device; `auth-verify` passes a `token_hash` only for an account with an email address and no phone number.

### Existing [EXISTS]
```
Mini = {"id","first_name","gender","age","area","job_title","intent","photo_path"?,
        "prompts":[{"question","answer"}]}
```
| RPC | Returns | Errors |
| --- | --- | --- |
| `admin_review_queue()` [owner, reviewer] | ≤50 × `{"user_id","first_name","age","gender","city_code","area","job_title","company","education","submitted_at","legal_initial","verification":{"status","liveness_passed","name_match","face_match_score"}?,"photos":[{"id","path","position","moderation","has_face","matches_selfie"}],"prompts":[{"id","question","answer","moderation"}],"flags":[string]}`; also `intent`, `height_cm`, `languages`, `interview` [{`question`,`answer`}] (written ones), `verification.checked_by`, `verification.selfie`, `with_safety`, `edits`? (text changed since it was sent in, and waiting: send it back as `seen_edits`), `claim` {`by`,`mine`,`at`}?; `verification.name_match` is computed for a video call | |
| `admin_review_profile(user_id uuid, decision 'approve'\|'reject'\|'request_changes', reason text=null 5..500, seen_edits text=null)`; `approve` needs `seen_edits` to be the queue's current `edits` | `{"state"}` | `not_pending, need_3_photos, need_3_prompts, reason_required, invalid_decision`, `with_safety`, `changed` |
| `admin_claim(kind 'review'\|'verification'\|'support', item_id uuid, take_over bool=false)` says who is on an item; a claim lasts 30 minutes | `{"by","mine","at"}` | `not_allowed, not_pending` |
| `admin_review_selfie(user_id)` [owner, reviewer] the selfie of a profile under review; audited. Then `download` from bucket `selfies` | path text | `not_found` |
| `admin_review_decided(user_id)` [owner, reviewer] what became of a profile no longer in the queue | `{"first_name","decision","by","mine","at"}`? | `not_allowed` |
| `admin_review_flag(user_id, category, note text 5..500)` [owner, reviewer] sends a waiting profile to the safety queue; it can't be approved while there | `{"report_id"}` | `not_pending, invalid_category, reason_required, already_sent` |
| `admin_reopen_profile(user_id, note text 5..500)` [owner, safety] lets a refused profile be sent in again. `reject` is otherwise final: `submit_profile` gives `profile_refused` and `profiles.rejected_final_at` is set | void | `not_found, reason_required` |
| `admin_moderation_queue()` | ≤100 × `{"queue_id","item_type","item_id","user_id","reason","created_at","first_name","job_title","company","education","photo_path","photos","prompt_answer","note_text"}` (`item_type` `note` is a note sent with a yes; `admin_moderate` approves or refuses it, and a refused one is never shown). For `item_type` `profile`, `photos` = `[{"photo_id","storage_path","position","moderation"}]`, otherwise `null`. For `item_type` `message` also `message_text` and `message_context` (up to 5 earlier messages, oldest first: `{"from": "sender"\|"other", "body", "created_at", "held"}`); `reason` is `chat_hold` or `ai_screen`. Approve delivers a held message; reject keeps it hidden, or takes a delivered one out of the chat. Each also has `age`, `city_code`, `main_photo_path`, `other_first_name`, `refused_30d` | |
| `admin_moderation_extras()` [owner, reviewer] by queue id: `{"question"?, "previous": {"question","answer"}?, "safety": "open"\|"closed"?}` (`previous` is what an edited prompt answer said when last approved) | object | |
| `admin_sent_to_safety()` [owner, reviewer] what staff sent to safety: open, or closed in the last 30 days. The decision word, never safety's note | ≤50 × `{"report_id","user_id"?,"queue_ids","first_name"?,"category","sent_at","sent_by"?,"mine","open","decision"?,"decided_at"?,"decided_by"?}` | |
| `admin_moderate_to_safety(queue_id uuid, category, note text 5..500)` [owner, reviewer] categories as `admin_review_flag`. A message or note is refused and reported; a photo, answer or profile stays pending and can't be approved while the report is open. The member isn't told | `{"report_id"}` | `not_pending, not_allowed, invalid_category, reason_required, already_sent` |
| `admin_moderate(queue_id uuid, decision 'approve'\|'reject', reason text=null)`; a change to the words gives the item a new `queue_id`, so a decision on the old one answers `not_pending` | void | `invalid_decision, not_pending, reason_required` |
| `admin_match_run(run_id uuid)` [owner, reviewer] | `{"run":{"id","city_code","kind","week_start","status","pool_size","pairs_considered","pairs_proposed","params"},"pairs":[{"intro_id","status","final","is_explore","note_for_a","note_for_b","score_ab","score_ba","parts":{"ab","ba"}?,"a":Mini,"b":Mini}]}` | `not_found` |
| `admin_swap_candidates(intro_id uuid, keep_id uuid)` | `[{"member":Mini,"final","score_ab","score_ba","parts","at_cap"}]` | `not_found` |
| `admin_pair_action(intro_id uuid, action 'approve'\|'hold'\|'edit_note'\|'swap', swap_with uuid=null, note_for_a text=null, note_for_b text=null, keep_id uuid=null)` | `{"intro_id","status"}`. A note left out is kept; an empty one is cleared | `not_found, already_sent, too_long` (220), `contains_contact_details, note_required, invalid_swap, at_cap, invalid_action` |
| `admin_approve_all(run_id uuid, min_score num=0.75)` | `{"approved","skipped_no_note"}` | `not_found` |
| `admin_send_drop(run_id uuid)` may take up to 120 s (10,000 members take several seconds) | `{"members","cancelled"}` | `stale_run, not_found` |
| `engine-trigger` Edge `{"kind":"weekly"\|"manual"\|"event"\|"notes","city_code"?,"event_id"?,"intro_ids"?,"test"?}` [owner, reviewer]; `"test": true` (only with `manual`) matches test members only, otherwise test members are never matched | 202 `{"accepted": true}`; `notes`: `{"rewritten","not_agreed","model_notes"}`; `not_agreed` counts pairs left alone because one has not agreed to the notice in force | `engine_not_configured` 503, `engine_unavailable` 502, `not_allowed` 403 |

Direct reads [EXISTS]: `match_runs`, `match_run_pool`, `pair_scores` (owner, reviewer, analyst); `introductions` (owner, reviewer); `moderation_queue`; `reports` granted columns; `audit_log`, `staff_roles` (owner).

### New
| RPC [roles] | Returns | Errors |
| --- | --- | --- |
| `admin_home()` [any] | `{"queues":[{"queue":"review"\|"moderation"\|"verification"\|"safety"\|"pairs"\|"events"\|"data_requests","count": int,"oldest_at": ts?,"overdue": int}],"alerts":[{"id","kind","severity":"p0"\|"warn"\|…,"text","at"}]}`, only queues the role may open: review, moderation, pairs, events (owner, reviewer); verification, safety (owner, safety); data_requests (owner, support); support (safety only, when safety matters are open). `overdue` counts items past their time. `verification` counts checks waiting for a call, late after 48 h | |
| `admin_ack_alert(alert_id uuid)` only a role that can act on it, by kind (`alert_roles`): reports, check-ins and the like owner, safety; `support_safety` also support; matching owner, reviewer; money and data copies owner, support; venues, partners, settings and the server the owner; an unlisted `p0` owner, safety [EXISTS]. Staff read `ops_alerts`; the ones a report raises (`report_p0`, `report_p1`, `reported_has_dates`, `late_refund`, `partner_held`) are read by owner and safety only. Acknowledging stops the repeats | void | `not_found, not_allowed` |
| `admin_match_wants(user_ids uuid[], with_id uuid=null)` [owner, reviewer] by user id: `{"interested_in","age_min"?,"age_max"?,"age_must","problem"?}`; `problem` says why they can't be introduced to `with_id` | object | |
| `admin_hand_candidates(user_id uuid)` [owner, reviewer] up to 25 members who could be introduced to them today, longest without an introduction first; audited | [mini profile] | |
| `admin_create_intro(a_id uuid, b_id uuid, note_for_a text, note_for_b text)` [owner, reviewer] hand-picked, sent at once | `{"intro_id","status":"sent"}` | `invalid_pair` (the `details` say which rule: same person, not approved or on hold, other city, introduced or blocked before, not looking for each other, a must unmet), `note_required, too_long, contains_contact_details, mixed_world` |
| `admin_runs(city_code text=null)` [owner, reviewer] [EXISTS] | last 20 `{"id","city_code","kind","week_start","status","pool_size","pairs_proposed","approved","held","error","started_at"}`; each also has `waiting` (pairs not yet decided) | |
| `admin_week_run(city_code)` [owner, reviewer] | `{"week_start","run_id"?}`: the drop date the next weekly run is for (by `drop_weekday` and `drop_time`, skipping a week that has had its round), and its run if there is one | `not_allowed` |
| `admin_match_search(q text ≥2, city_code)` / `admin_match_member(user_id)` [owner, reviewer] | members who can be introduced, as the desk shows them | `too_short` |
| `admin_unmatched(city_code)` [owner, reviewer] no introduction in 7 days | `[{"id","first_name","gender","age","area","last_intro_at"?,"joined_at"}]` | `not_allowed` |
| `admin_verification_queue()` [owner, safety] | `[{"verification_id","user_id","first_name"?,"phone_e164","provider","step","selfie_path"?,"attempts","failure_reason"?,"waiting_since","missed_calls": int,"last_call_at": ts?,"call_note"?,"call_window": "10:00-20:00"}]`, oldest first, never yourself; reading it is audited. The selfie: Storage `createSignedUrl` on bucket `selfies`; it is deleted 30 days after the check, or 30 days after it started if unfinished; also `call_note_by`?, `claim`? | |
| `admin_selfie_checks()` [owner, safety] later selfies waiting, longest first, never yourself, and how many are still to be sent | `{"waiting":[{"check_id","user_id","first_name"?,"reason","selfie_at"}],"not_sent": int}` | |
| `admin_selfie_check(check_id uuid)` [owner, safety]; audited | `{"check_id","user_id","first_name"?,"phone_e164","reason": "yearly"\|"photos"\|"did_not_match"\|"staff","asked_at","selfie_at","note"?,"asked_by"?,"refusals","photos":[{"id","path","position","moderation","new": bool}]}` | `not_pending` |
| `admin_selfie_check_path(check_id uuid)` [owner, safety] the object in bucket `selfies`; audited | string | `not_found` |
| `admin_decide_selfie_check(check_id uuid, passed bool, note text=null 5..200)` [owner, safety]. Refused: the member reads `note` and sends another | `{"passed"}` | `not_pending, not_allowed` (yourself), `reason_required` |
| `admin_ask_new_selfie(user_id uuid, note text 5..500)` [owner, safety] "verify again": introductions stop until the new selfie is accepted | `{"check_id"}` | `reason_required, not_allowed, not_verified` |
| `admin_member_standing(user_id uuid)` [owner, safety] | `{"cancellations":[{"at","late","paused_until"?}],"selfie_check":{"id","reason","asked_at","due_by","selfie_at"?,"note"?,"held"}?,"last_checked_at"?,"face_kept": bool}` | |
| `admin_face_check(selfie_id uuid)` [owner, safety] for a verification or selfie check: banned faces the provider matched, and up to 12 kept pictures to compare by eye, likeliest first | `{"matches":[Face],"look_alikes":[Face],"kept": int}`; `Face = {"id","banned_at","gender"?,"birth_year"?,"city_code"?,"has_picture","similarity"?,"member_id"?,"first_name"?}` | `not_found` |
| `admin_banned_face_path(face_id uuid)` [owner, safety] the object in bucket `banned-faces`; audited | string | `not_found` |
| `admin_review_stats()` [owner, reviewer] the median wait for a profile decision | `{"days": 30, "decided": int, "median_seconds": int?}` | |
| `admin_verification_missed(verification_id uuid, note text=null ≤500)` [owner, safety] nobody answered. Uses no try; the member is told that we rang (once a day) | `{"missed_calls","last_call_at"}` | `not_pending, not_allowed` (yourself), `too_long`, `already_claimed, just_recorded` (within 3 minutes) |
| `admin_verify_member(verification_id uuid, decision 'pass'\|'fail', dob date=null, legal_name text=null, doc_kind 'aadhaar'\|'pan'\|'passport'\|'driving_licence'\|'voter_id'=null, doc_last4 text=null, face_matches bool=null, reason text=null 5..500, doc_gender 'woman'\|'man'=null)` [owner, safety]. The gender on the ID is compared with the profile's when it is sent in (`gender_mismatch` flag). A pass needs `dob, doc_kind, doc_last4, face_matches: true`; a fail needs `reason`. A date of birth under `min_join_age` removes the person, whichever decision was sent | `{"status": "passed"\|"failed","state"}`; `state: "removed"` when under age | `invalid_decision, not_pending, not_allowed` (yourself), `dob_required, doc_required, last4_only, face_required, reason_required`, `already_claimed` |
| `admin_safety_holders()` [owner, safety] the sign-in address of whoever has each open report and incident | object by id | |
| `admin_identity(user_id uuid)` [owner, safety] what the passed identity check recorded; audited | `{"dob","legal_name","doc_kind"?,"doc_gender"?,"doc_last4"?,"checked_at"}?` | |
| `admin_identity_correct(user_id uuid, dob date, legal_name text, doc_gender text, reason text 5..500)` [owner, safety] a typo on the call; a blank name keeps what is recorded; audited by field name | void | `not_allowed, reason_required, id_number, dob_required, name_required, name_digits, invalid_gender, underage_dob, not_found, no_change` |
| Function `admin-unblock-phone` `{phone, reason}` [owner, not published] lifts the 90-day under-age block on a number | `{"unblocked": true}` | `invalid_phone, reason_required, not_blocked, still_removing, not_allowed` |
| `admin_safety_queue()` [owner, safety] | SafetyItem[]: open reports and escalated check-ins, open first, then by priority and `respond_by`; a check-in the member answered late stays for 24 h. A report a member of staff sent has `raised_by_staff` {`by`,`at`} | |
| `admin_report(report_id uuid)` [owner, safety] | SafetyItem plus `"resolution"?, "evidence":{"messages":[{"id","sender_id","body","created_at","held"}],"profile":{…}}, "history":[{"id","category","priority","status","created_at","resolution"}], "other_dates":[{"date_id","starts_at"?,"venue_name"?,"status","with":{"id","first_name"}}]` (dates still choosing a time included), `"reported_held": bool`, `"by_member"?` when the member who made it has since been erased; for category `no_show` also `"claimant_payment": {"payment_id","amount_paise","status","refundable_paise"}?` (the reporter's date pass), and `"no_show": {"date_id","claimant_id","outcome": "disputed"\|"penalty"\|"upheld"\|"lifted"}?` when there is a claim to decide; for context `event` `"event": {"event_id","title","starts_at","ends_at","city_code","venue_name","host":{"id","name"},"status":"not_approved"\|"live"\|"past"\|"cancelled","going"}`; `event`, `no_show` and `claimant_payment` are `null` when they don't apply; reading it is audited; also `notes` [{`text`,`by`,`at`}], `closed` {`at`,`by`}?, `waiting_since`?, `date.status`, `date.cancelled_at`, `date.cancel_kind`, `date_payments` [{`user_id`,`payment_id`,`amount_paise`,`status`,`refundable_paise`}]; `raised_by_staff`?, and `other_person` {`id`,`first_name`?,`phone_e164`}? for a report no member made about a chat or a note: whom it was written to | `not_found` |
| `admin_report_reopen(report_id uuid, note text 5..500)` [owner, safety] a closed report goes back to the queue, held by the caller. What was done to the member stays. Not for a decided no-show or a closure as under age | `{"status": "in_review"}` | `not_found, not_closed, account_gone, not_allowed, final_decision, note_required` |
| `admin_close_underage(user_id uuid, reason text 5..500, dob date=null, report_id uuid=null)` [owner, safety] a verified account found under age: dates to come cancelled and both refunded, signed out, texted, the number refused for 90 days and the account erased (`member-access`; while `erasure_is_held` (an open safety case, or a date of theirs from an hour before its start until 12 hours after), it stays closed and `hard-delete` erases it once that is over); closes the report named | `{"dates_cancelled": int}` | `not_allowed, reason_required, id_number, dob_required, not_underage, not_found, already_closed, banned, already_ordered, not_verified` |
| `admin_report_update(report_id, note text=null ≤1000, priority 'p0'\|'p1'\|'p2'=null, waiting bool=null)` [owner, safety]. Changing the priority needs a note | `{"priority","respond_by","waiting_since"?}` | `not_found, already_closed, not_allowed, too_long, note_required, nothing_to_record` |
| `admin_closed_incidents()` / `admin_incident(checkin_id)` [owner, safety] missed check-ins and calls for help that are closed; `admin_incident` is audited | `{"checkin_id","date_id","reason","priority","opened_at","resolved_at"?,"outcome"?,"note"?,"handled_by"?,"member","other"?,"venue_name"?,"starts_at"?}` (a list for the first) | `not_found` |
| `admin_lift_penalty(user_id, note text 5..500, date_id uuid=null)` [owner, safety] ends a pause on introductions; with `date_id`, takes back the no-show recorded on that date | `{"cooldown_until": null}` | `not_allowed, reason_required, not_found, nothing_to_lift` |
| `admin_report_action(report_id uuid, action 'claim'\|'dismiss'\|'warn'\|'suspend'\|'ban', note text=null 5..500)`; a note is needed except to claim. `warn` sends the member a fixed warning; the reporter is told that it was reviewed or acted on | `{"status": "in_review"\|"actioned"\|"dismissed"}` | `invalid_action, not_found, already_closed, note_required, not_allowed` (a report about yourself) |
| `admin_checkin_resolve(checkin_id uuid, outcome 'safe'\|'unreachable'\|'police', note text 5..500)` | void | `not_found, already_closed, invalid_outcome, note_required` |
| `admin_no_show_decide(report_id uuid, decision 'uphold'\|'lift', note text 5..500)` [owner, safety]. `uphold`: the claim stands; the other is paused 14 days and less reliable, and the claimant's date pass is refunded. `lift`: nobody is penalised, and a penalty already applied is taken back (a refund already made stays). Closes the report and tells both | `{"outcome": "upheld"\|"lifted", "refunded_paise"}` | `invalid_decision, not_found, no_claim` (not a no-show report about a date), `already_closed, not_allowed` (your own date), `note_required`, `answer_pending` (`uphold` while the other still has time to answer) |
| `admin_restricted_members()` [owner, safety] banned and suspended members, newest first; audited | `[{"user_id","first_name"?,"phone_e164"?,"status": "banned"\|"suspended","since","reason"?,"by": {"id","email"}?,"history": [{"action","at","by"?,"reason"?}],"appeals": [{"request_id","reference","topic","message","status","created_at","replies":[{"text","at"}]}]}]`; `appeals` is what they have written to support since; answer with `admin_support_reply`, lift with `admin_unban` or `admin_unsuspend`. Refused profiles are listed too (`status` `rejected`); replies carry `from` `mila`\|`member` | `not_allowed` |
| `admin_checkin_claim(checkin_id uuid, take_over bool=false)` [owner, safety] says who is phoning; quiets the alert. The item's `assigned_to` shows it | `{"assigned_to"}` | `not_found, already_closed, already_claimed` (pass `take_over: true`) |
| `admin_cancel_date(date_id uuid, note text 5..300)` [owner, safety] cancels one date that hasn't started, refunding both | `{"status": "cancelled"}` | `reason_required, not_found, not_open` |
| `admin_member_search(q text ≥2)` [owner, support, safety] | ≤25 × `{"id","first_name","age","city_code","state","suspended","is_test"}`; matches the id, the start of the first name, or a whole phone number; audited without the text typed | `too_short` |
| `admin_member(user_id uuid)` same roles | `{"profile":{"id","first_name","age","gender","city_code","area","intent","job_title","company","education","photos":[{"path","moderation"}],"prompts":[{"question","answer"}]},"account":{"phone_e164","email","created_at","last_active_at","state","suspended_at","suspend_reason","reliability","cooldown_until","is_test"},"verification":{"status","provider","completed_at","doc_last4"}?,"intros":[{"intro_id","status","sent_at","with"}],"dates":[{"date_id","status","starts_at","venue_name","cancel_kind","cancelled_at"?,"cancelled_by"?,"cancel_note"?,"with"}],"payments":[{"payment_id","date_id","purpose","amount_paise","status","created_at"}],"reports_by":[{"id","reported_id","category","priority","status","created_at"}],"reports_about":[{"id","reporter_id"?,"category","priority","status","created_at"?,"resolution"}],"audit":[{"at","action","actor_kind","actor_id"?,"meta"?,"by"?,"date"?: {"starts_at"?,"venue_name"?,"with"?}}]}`; audited. Staff who don't work safety (support) are not told who reported: no `reports_by`, no `reporter_id`, the decision word without its note, no `suspend_reason`, no free text in the history but their own and what the member sees, no other person's call for help, no `created_at` on `reports_about`, and `cancel_kind` "safety" and its `cancelled_at` left out (refunds for it read "cancelled"). Looks at the member by other screens are not listed. A date whose other account is erased leaves a `date_with_closed_account` entry. The history takes in cancellations of their dates, and data copies asked for, made and downloaded; `by` names the staff member for those and for deletions. `account.deletion_days`, `account.erasing` (signing in no longer brings it back), `account.erasure_held` (a safety case or a date under way), `account.closed_underage`. A time of theirs that the café or staff took off sale reads `date_time_closed` (`meta.by_kind`, `meta.reason`). Also `account.rejected_final_at/review_note/erase_after`, `incidents` (as `admin_incident`; `note` for owner and safety only), `no_shows` [{`date_id`,`outcome`,`at`,`by`}], `support` (as the support queue; safety staff see safety matters only) | `not_found` |
| `admin_members_by_state(state text=null)` [owner, support, safety]; audited when a state is chosen | `{"counts":{state: int},"members":[{"id","first_name"?,"phone_e164","city_code"?,"created_at","last_active_at"?,"is_test"}]}` | `invalid_status` |
| `admin_waitlist(city_code)` [owner, support] / `admin_admit_one(waitlist_id)` [owner] | `{"city","counts":[{"gender","waiting","admitted","oldest_at"?}],"sources":[{"source","partner"?,"joined","admitted"}],"waiting":[{"waitlist_id","phone_e164","gender","source","partner"?,"joined_at","user_id"?,"first_name"?}]}` (`sources` counts everyone who ever joined the city's list; the site passes a link's tag from `/`, `/download`, `/i`, `/p` and `/e` to the app and the browser version) / `{"user_id"?,"told":"push"|"sms"|"nothing"}` | `not_found` |
| `admin_request_export(user_id, reason)` / `admin_delete_member(user_id, reason)` [owner, support], reason 5..500, for someone who wrote in | `{"request_id","status"}` / `{"hard_delete_on"}` | `reason_required, not_found, request_pending, not_allowed, already_ordered` |
| `admin_export_file(request_id)` [owner] a copy staff asked for, for an account that can't sign in (banned or deleted); audited. Then `download` from bucket `exports`, which Storage gives no other role | path text | `not_found, not_allowed` |
| `admin_suspend(user_id, reason)` / `admin_unsuspend(user_id, note)` [owner, safety] [EXISTS]; reason and note 5..500 | `{"suspended"}` | `reason_required, not_found, not_allowed` (lifting your own) |
| `admin_ban(user_id, reason 5..500)` / `admin_unban(user_id, note 5..500)` [owner, safety]. A ban cancels their dates (refunding the other person), ends every session and, within a minute, stops sign-in and blocks the number. Unban restores the state they had; nothing cancelled comes back | `{"state","dates_cancelled","refunds"}` | `reason_required, not_found, not_allowed` (yourself) |
| `admin_message_member(user_id, text ≤500)` [owner, support, safety] | void (in-app plus push) | `too_short, too_long, not_found` |
| `admin_breach_preview(people text[]=null)` [owner] whom a breach notice would reach; `null` = every account that is not erased (banned and deleted ones too), else the members the lines name: account id, email, or phone with or without +91. Test accounts are left out in production | `{"members","texts","emails","devices","unmatched": [first 20 lines],"unmatched_count","contact_line","sms_template": bool}` | `too_many` |
| `admin_breach_send(subject text 5..80, message text 40..1500, people text[]=null)` [owner] queues the message to each: in the app with a push, by text, and by email where there is an address; audited | `{"id","members","texts","emails"}` | `bad_subject, bad_message, nobody, too_many, already_sent` (the same words and list within 10 minutes) |
| `admin_breach_retry(notice_id uuid)` [owner] sends again the texts and emails that failed | int: how many | `not_found` |
| `admin_breach_notices()` [owner] newest first; `delivery` is `null` once the rows are cleared after 90 days | `[{"id","subject","message","everyone","members","texts","emails","at","by"?,"delivery": {"read","push": {"sent","waiting"},"sms": {"sent","failed","waiting","why": [error]},"email": {same}}?}]` | |
| `admin_cafe_attendance(date_ids uuid[])` [owner, safety, support] what cafés said about these dates | `[{"date_id","user_id","came": bool,"at"}]` | |
| `admin_cafe_no_shows()` [owner, safety] dates of the last 14 days where a café says someone didn't come | `[{"date_id","venue","starts_at","people":[{"id","first_name"?,"came": bool?}],"claim": "disputed"\|"penalty"\|"upheld"\|"lifted"?, "claimed": bool}]` | |
| `admin_refund(payment_id uuid, amount_paise int, note text 5..500)` [owner, support] [EXISTS] part or all of what is left. A refund while a no-show is still disputed is recorded as `no_show`; decide the claim itself with `admin_no_show_decide`. Audited | `{"refund_id","status":"pending"}` | `too_much, not_captured, note_required, not_found, not_allowed` |
| `admin_member_payments(user_id uuid)` [owner, support, safety] that member's payments with their refunds, as in `admin_payments` | list | |
| `admin_payments(status text=null, q text=null ≥3)` [owner, support] last 200, newest first; `status` is a payment status or `problem`; `q` is a name, phone, receipt, order or payment id | `[{"payment_id","user":{"id","first_name"},"date_id","purpose","amount_paise","currency","status","receipt_number","problem","razorpay_order_id","razorpay_payment_id","created_at","refundable_paise","refunds":[{"refund_id","amount_paise","reason","status","note","created_at"}]}]`; `problem` is `amount_mismatch` or `null` | `invalid_status, too_short, not_allowed` |
| `admin_partners()` [owner] [EXISTS] | `[AdminPartner]` = `{"id","name","kind","city_code","contact_email","share_bps","share_months","is_active","vetted_at"?,"vetting"?,"live": bool,"held": bool,"created_at","users": int,"events": int,"cafes":[{"id","name","is_active","booked_dates","other_events":[{"title","host","starts_at"}]}]}`; `held` = hidden by an open event report. Switching a partner off closes its cafés and holds other hosts' events at them, as a closed day does | `not_allowed` |
| `admin_partner_save(partner jsonb)` [owner] without `id` creates. Keys: `name` 1..80, `kind`, `city_code`, `contact_email`, `share_bps` 0..5000 (default 2500), `share_months` 0..36 (default 6), `is_active`. Switching a partner off cancels their coming events, tells the guests, and mails the host about each one they had sent in | `AdminPartner` | `invalid_partner` (`hint` = fields), `not_allowed` |
| `admin_partner_vet(partner_id uuid, checklist jsonb)` [owner]: booleans `video_call, two_references, venue_permission, code_of_conduct`, optional `note` ≤500. All four true makes the partner live | `AdminPartner` | `invalid_partner, not_allowed` |
| `admin_partner_users(partner_id uuid)` / `admin_partner_user_remove(user_id uuid)` [owner] | `[{"user_id","email","added_at","last_sign_in_at"?}]` / void | `invalid_partner, not_allowed` |
| `admin_events_queue()` [owner, reviewer] waiting events and waiting changes, oldest first | `[{"event_id","title","description"?,"image_url"?,"partner":{"id","name","kind","live","vetted"},"city_code","venue": Venue?,"starts_at","ends_at","capacity","age_min"?,"age_max"?,"target_women_share"?,"price_paise","is_test","submitted_at","change_of_live": bool,"changed": [field]?}]`; for a change to a live event the values are the proposed ones and `changed` names what differs. Each also has `history` [{`at`,`note`}], and `place` {`partner`,`can_be_told`}? when another partner runs the place; `venue_shut` (about the day it would be on), `approve_held` (the café's yes is needed first), and `first_dates` [{`starts_at`,`booked`,`capacity`}] on offer at the café while it runs | `not_allowed` |
| `admin_event_guests(event_id)` [owner, safety]; audited | `[{"user_id","first_name","gender","age","phone_e164","status","checked_in_at"?,"reserved_at","suspended"}]` | `not_found` |
| `admin_events_past()` [owner, reviewer, safety] over or cancelled | list with `going`, `checked_in`, `cancelled_at`?, `cancel_reason`? | `not_allowed` |
| `admin_event_edit(event_id, title 3..80, description text=null ≤2000)` [owner, reviewer] corrects the words only; the host is mailed when something changed | void | `not_found, not_open, change_waiting, invalid_title, too_long, contains_contact_details` |
| `admin_event_decide(event_id uuid, decision 'approve'\|'request_changes', note text=null 5..500)` [owner, reviewer] | `{"event_id","status":"live"\|"draft"}`; `request_changes` needs the note, which the host reads as `review_note`; refusing a change leaves the event live as it was. The host is emailed either way | `note_required, not_pending, invalid_decision, partner_not_vetted, venue_shut, not_allowed` |
| `admin_events(city_code text=null)` [owner, reviewer, safety] approved events not yet over | `[{"event_id","title","city_code","host":{"id","name"},"venue_name","starts_at","ends_at","capacity","going","waitlisted","change_waiting": bool,"venue_shut": bool,"is_test"}]` | `not_allowed` |
| `admin_event_venue_open(event_id uuid)` [owner, reviewer, safety] staff have the café's yes: an event held because its café closed the day, or its partner was switched off, takes names again (the host of a listed one is mailed), and one waiting for approval, or a change waiting to move there, can be approved | | `not_found, not_allowed` |
| `admin_event_cancel(event_id uuid, reason text 3..300)` [owner, reviewer, safety] guests are told, the host is emailed the reason, its codes stop working | void | `not_found, not_editable` (not live), `reason_required` |
| `admin-invite-user` Edge `{"email","kind":"partner","partner_id","resend"?: bool}` or `{"email","kind":"staff","role"}` [owner] | `{"invited": true, "link": string?}`; `link` when no mail server is configured or the mail failed, to hand over personally. It works once, for an hour; inviting again sends a fresh one to someone who never signed in, and `resend: true` sends one to a partner's user who has | `invalid_email, invalid_request, already_member` (a member's address, or they have that access and have signed in), `other_partner` (the address opens another partner's pages), `not_found` (partner), `site_url_missing, not_allowed` (403) |
| `admin_staff()`, `admin_staff_revoke(user_id uuid, role)` [owner] | `[{"user_id","email","roles": [staff_role],"mfa": bool,"granted_at","last_sign_in_at"?}]`; revoke → void | `not_found, last_owner` |
| `admin_access_review()` [owner] the last quarterly look at who can get in, and when the next is due (90 days after it, or after the first role was given). Past due, the daily job `access-review-watch` raises `access_review_due` | `{"last": {"at","by"?,"note"?}?, "due_at"?}` | |
| `admin_access_reviewed(note text=null ≤500)` [owner] records one, with who held which role that day | as `admin_access_review` | `too_long` |
| `admin_staff_mfa_reset(user_id uuid)` [owner] removes a colleague's authenticator and signs them out, so they can set up a new one | `{"removed": int}` | `not_found, not_allowed` (your own) |
| `admin_config()` [owner] | `{"config":[{"key","value","is_public","description","updated_at","editable"}],"flags":[{"key","city_code"?,"enabled","supported"}],"cities":[City],"history":[{"at","by": email,"action","key","before","after"}]}`, `City` = `{"code","name","is_open","weekly_matching_open","require_pair_review","max_male_share"}` | `not_allowed` |
| `admin_config_set(key text, value jsonb)` [owner] | `{"key","value","updated_at"}` | `unknown_key, not_supported, invalid_value` (show `details`), `mfa_needed` |
| `admin_config_check(key text, value jsonb)` [owner] what saving would say, without saving | problem text, or null | `not_allowed` |
| `admin_flag_set(key text, city_code text, enabled bool)` [owner]; `city_code` null is the default, `enabled` null removes a city's own setting. Flags without the feature behind them (`supported: false`) can't be switched on | the flag | `unknown_key, not_supported, invalid_value` |
| `admin_city_set(city_code text, is_open bool=null, weekly_matching_open bool=null, require_pair_review bool=null, max_male_share num=null)` [owner]; null keeps | `City` | `invalid_value` |
| `admin_city_pool(city_code text)` [owner] who could be introduced today: approved or active, not paused, held or closed, agreed to the notice, not a test account. The settings page shows it before switching weekly introductions on (the aim is about 150 women and 150 men) | `{"name","weekly_matching_open","women","men","nonbinary"}` | `invalid_value` |
| `admin_areas(city_code text)` [owner] | `{"areas":[{"area_id","city_code","name","lat","lng","members","venues"}],"travel":[{"from_area_id","to_area_id","minutes"}]}` | `not_allowed` |
| `admin_area_save(city_code text, name text, lat float, lng float, area_id uuid=null)` [owner]; a new area gets estimated travel times to and from every other | `{"area_id","travel_added"}` | `invalid_value, not_found` |
| `admin_travel_set(times jsonb)` [owner] ≤5000 × `{"from_area_id","to_area_id","minutes","both_ways"?: bool}` | `{"updated": int}` | `invalid_value` |
| `admin_metrics(city_code text=null, from_date date=null, to_date date=null)` [any staff]; default the last 56 days, at most 400 | `{"from_date","to_date","city_code"?,"tiles":[{"key","value"?,"numerator","denominator","target"?}],"weeks":[{"week","sent","mutual","booked","completed","both_showed","meet_again"}],"partners":[{"partner_id","name","city_code","events","members_brought","verified","passes","share_paise"}]}`. Tile keys: `women_share, waitlist_to_verified, mutual_rate, booked_rate, show_up_rate, meet_again_rate, paying_men, verified_per_event, days_to_first_intro, dates_booked, passes_sold`. Weeks are cohorts by the Monday an introduction was sent. Test members excluded | `invalid_value, not_allowed` |
| `admin_fairness()` [any staff] the open cities: who has been in the pool 4 weeks and had no introduction in the last 4, by gender, age band and area; `over` marks a group of 5 or more at over 1.5 times the city's share. `fairness_watch` records it once a month and raises `fairness_gap` (owner, reviewer) | `[{"city_code","name","weekly_matching_open","weekly_matching_since"?,"now"?: {"eligible","missed","share"?,"groups":[{"by":"gender"\|"age"\|"area","group","eligible","missed","share","over"}]},"checks":[{"month","checked_at","eligible","missed","share"?,"over":[group]}]}]` | `not_allowed` |
| `admin_date_feedback(show text='matching'\|'concerns', city_code text=null, before ts=null)` [owner, safety] audited. `matching` holds only answers of members who agreed to research; `concerns` anyone's "did not feel safe" or "not as their profile". `totals` count everyone over 28 days | `{"totals":{"since","answers","meet_again_yes","meet_again_not_sure","meet_again_no","felt_unsafe","not_as_profile","research"},"rows":[{"date_id","created_at","city_code","date_at"?,"member_id","member","other_id","other","meet_again"?,"matched_profile"?,"felt_safe"?,"showed_up","comment"?,"parts"?}],"more"}` (50 a page; pass the last `created_at` as `before`) | `invalid_value, not_allowed` |
| `admin_pair_profiles(intro_id uuid)` [owner, reviewer] both whole profiles; each read is audited | `{"intro_id","run_id"?,"city_code","status","final"?,"note_for_a"?,"note_for_b"?,"score_ab"?,"score_ba"?,"parts"?,"travel_minutes"?,"a":Full,"b":Full}`; `Full` = Mini without `photo_path`, with `interested_in, company, education, height_cm, languages, religion, diet, smoking, drinking, has_children, wants_children, photos: [path], interview: [{"question","answer"}], preferences: [{"attribute","importance","value"}]` | `not_found, not_allowed` |
| `admin_service_levels()` [any staff] from the host's reports; `uptime` counts a time with no report as down | `{"hour":{"requests","errors","api_requests","api_under_400","slow_queries","p95_ms"?,"last_report"?},"month":{"since"?,"requests","errors","api_requests","api_under_400","uptime"?},"days":[{"day","requests","errors","api_requests","api_under_400","worst_p95_ms"?,"slow_queries","failed_minutes"}]}` | `not_allowed` |
| `admin_travel_status(city_code text)` [owner] where the city's travel times came from: `estimate` (straight line), `staff` (typed, never overwritten), `google`, `ola` | `{"last"?: {"at","source","saved","missed","failed"},"pairs":{source: int}}` | `not_allowed` |
| `admin_support_queue()` / `admin_support_closed()` [owner, support; safety sees safety matters only: the safety topic, and anything written by someone suspended or refused] open messages most urgent first / the last 100 closed | `[{"request_id","reference","topic","message","status","created_at","respond_by"?,"overdue","closed_at"?,"close_note"?,"closed_by"?,"claim"?,"member": {"id","first_name","state","phone_e164","email"?,"suspended","refused"}?,"replies":[{"from": "mila"\|"member","text","at","by"?,"by_email"?,"delivery": {"push","text","email"}?}]}]`; `member` is `null` once they are erased; `delivery.push` is `seen`\|`delivered`\|`waiting`\|`no_phone`\|`not_delivered`; `delivery.text` is `waiting`\|`sent`\|`failed`\|null | `not_allowed` |
| `admin_support_reply(request_id uuid, text text 1..2000, close bool=false, seen_replies int=null)` [owner, support, safety as above] reaches the member in the app, and by email if they gave one. Send `seen_replies` = the length of `replies` shown | void | `too_short, too_long, not_found` (also closed), `not_allowed, already_claimed, replied_meanwhile` |
| `admin_support_close(request_id, reason text 5..500)` [same] without a reply; a grievance still waiting needs one | void | `not_allowed, not_found, reason_required, reply_needed, already_claimed` |
| `admin_data_requests()` [owner, support] | `{"exports":[{"request_id","user_id","first_name","status","requested_at","completed_at"?,"error"?}],"deletions":[{"user_id","first_name","state","requested_at","hard_delete_on","held": bool}],"erased_last_30_days": int}`; `held` = waiting on an open safety report. `exports` also have `requested_by`?, `staff_can_download` (this viewer may; owners only) and `sent_by_staff` (waits for an owner to send it on) | `not_allowed` |
| `admin_erase_member(user_id uuid, reason text 5..500)` [owner] erases now, for a request made to us (also a banned member's) | `{"hard_delete_on"}` | `reason_required, not_found, not_allowed` (a staff account) |

### Cafés [owner] [EXISTS]
```
AdminVenue = Venue + {"city_code","area_id","photo_path"?,"partner_id"?,"partner_name"?,"is_active","is_test",
                      "contact_name"?,"contact_email"?,"contact_phone"?,"can_be_told": bool,
                      "created_at","free_slots_7d": int}
AdminSlot  = {"id","starts_at","duration_min","capacity","booked","cancelled_at"?}
```
| RPC | Returns | Errors |
| --- | --- | --- |
| `admin_venues()` | `[AdminVenue]`, by city and name | `not_allowed` |
| `admin_venue_save(venue jsonb)` without `id` creates; with `id` changes only the keys sent. Keys: `name` 1..80, `city_code`, `area_id`, `address` 1..300, `lat` + `lng` (both, or both `null`), `first_date_menu` ≤500, `partner_id`, `contact_name` ≤80, `contact_email`, `contact_phone`, `is_active`, `is_test` (only when creating), `photo_path`. A switched-off partner's café can't be open | `AdminVenue` | `invalid_venue` (`hint` = JSON array of fields), `not_found`, `partner_off` |
| `admin_venue_slots(venue_id uuid, from date=null)` from that day, else from yesterday; up to 500 | `[AdminSlot]` | `not_found` |
| `admin_venue_slots_bulk(venue_id uuid, weekdays int[] 1=Monday..7, times text[] "HH:MM" city time, from_date date, weeks int 1..8, capacity int 1..20, duration_min int=75 15..240)` past times and existing ones are skipped; a cancelled one comes back | `{"created","skipped","free_next_7_days": int?}` | `invalid_venue` (bad input; see `details`), `not_found` |
| `admin_slot_history(slot_id uuid)` [owner] why a time was taken off and whose dates were on it | `{"cancellations":[{"at","by_kind","by"?,"reason","dates_moved"}],"dates":[{"date_id","was","status","starts_at"?,"venue_name"?,"members":[{"id","first_name"}]}]}` | |
| `admin_slot_cancel(slot_id uuid, reason text 5..500)` dates on it go back to choosing, with full refunds | `{"dates_moved": int}` | `reason_required, not_found, too_late` (started) |

Picture: upload to Storage `venue-assets/{venue_id}/{uuid}.jpg` (JPEG, PNG or WebP, ≤ 8 MB; public bucket, owner writes), then save `photo_path` = `{venue_id}/{uuid}.jpg`. Members get it as `venue.photo_url`, built from `app_config.api_url` when set (production should set it, e.g. `"https://api.example.com"`), otherwise from the address the request came in on.

Fewer than 6 free real times in a city in the next 7 days raises the `slots_low` alert; a matched pair with nothing to pick for an hour raises `slots_none`.

## 12. Web pages without sign-in
`/`, `/privacy`, `/terms`, `/safety`, `/contact` (grievance officer), `/delete-account` (Google Play requires a public way to ask: sign in by phone code on the page, then `delete-my-account`), `/verified`, `/i/{code}`, `/p/{code}`, `/e/{code}` (show the code and store buttons; call `check_code`), `/s/{token}`, `/.well-known/assetlinks.json`, `/.well-known/apple-app-site-association`, `/healthz`, `/healthz/engine` (200 when the matching engine answers, 503 when not). `POST /report-error` takes an error a page met in the browser and, with `SENTRY_DSN` set, passes it on scrubbed; it takes posts from the site itself only and always answers 204.
`/s/{token}` sends `Referrer-Policy: no-referrer`, `Cache-Control: no-store`, `X-Robots-Tag: noindex`.

## 13. Never callable by clients
Service role, cron or internal only, blocked at the proxy as well: `push-send, payments-reconcile, refunds-send, email-send, ops-alert, chat-screen, member-access, banned-faces, embed-answers, purge-files, export-build, hard-delete, auth-send-sms, travel-times`. The database signs its scheduled calls (`x-cron-signature`, so the secret never sits in its request queue); an operator may send `x-cron-secret` instead. `auth-verify` is reached only through the `/auth/v1/verify` rewrite, which must cover **GET as well as POST**, or the lock can be walked around. The `before-user-created` hook is a database function only Auth may call. `healthz` (GET, no key) is open for the uptime monitor. Reachable by providers with a signature: `verification-webhook, razorpay-webhook`. `banned-faces` (every five minutes while a ban or unban is waiting) copies one picture of a banned member into the private bucket `banned-faces`, adds it to the provider's banned faces when there is a provider, and removes both after an unban. A pair a staff member changes before it is sent is audited as `pair_changed` with `before` and `after` (`status`, `note_for_a`, `note_for_b`). `purge-files` answers `{"selfies_deleted","uploads_deleted","exports_deleted","event_assets_deleted"}`. The `mila` command on the server reports its disk and last backup with the service-role RPC `report_host_health(disk_used_percent int, last_backup_at ts=null)`; once it has reported, an hour of silence raises an alert. `mila restore` saves the rows of `erasures` (`user_id_hash`, `erased_at`) before it replaces the database and passes them to the service-role RPC `replay_erasures(erasures jsonb)` afterwards, which closes any account that came back and leaves it to the nightly erasure; it returns how many.

Granted to signed-in users only because row policies call them, not for client use: `can_see_profile(target)`, `can_see_photos(target)`, `is_date_participant(p_date_id)`, `is_staff(roles)`, `current_partner_id()`, `caller_is_test()`, `caller_is_open()`, `partner_is_hidden(p_partner_id)`. The web may call `is_staff`, `staff_session_current` and `current_partner_id` for routing.

`chat-screen` [EXISTS] is an optional second opinion on flagged messages and one in ten others, by a model, off unless `app_config.chat_ai_screening` is true **and** the function has `ANTHROPIC_API_KEY` and `CHAT_SCREEN_MODEL`. It sends the message and up to five before it, marked A and B, without names or ids. With all of them set, `data_handling.others` names the processor and members are asked to agree again. A bad or refused answer goes to the moderation queue as `ai_screen`; nothing is removed by the model.
