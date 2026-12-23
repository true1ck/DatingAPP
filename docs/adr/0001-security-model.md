# ADR 0001: the database is the security boundary

## Decision

The mobile app and web app talk to Postgres with the signed-in person's token, so anything they
can reach, a modified client can reach too.

- **Default deny.** `0001_extensions.sql` removes Supabase's blanket grants. Every table, column
  and function that a client may use is granted explicitly. A new object is private until then.
- **Row-level security on every table**, plus column grants where a row holds fields its owner
  must not see (verification scores, introduction scores, staff notes).
- **Writes with rules go through `security definer` functions**, each with `search_path = ''`.
  Service-role code (Edge Functions, the engine) writes what clients may not.
- **Errors** are raised as `errcode 'P0001'`, `message = <code>`, `detail = <sentence for people>`.
  Clients switch on the code and may show the sentence.
- **Server configuration** in `app_config` is private unless `is_public`; clients read the public
  part through `get_public_config`.
- **A server is production unless it says `local` or `ci`.** Only then may a vendor be replaced,
  and only by pointing the normal code at `tools/fakes`. There are no dry-run branches.
- **Test accounts** (`+91 00`, never issued) and test cafés and events are walled off from real
  ones by row policies and triggers.
- **Members don't see how they are scored** (reliability, ignored weeks, review marks) or the
  staff's suspension notes.
- **Scheduled calls are signed, not authenticated with the secret.** `pg_net` keeps requests in a
  table any database login can read, so the database sends an HMAC over the time, function name and
  body, valid for five minutes. A reader of the queue could at most repeat that one call, and every
  scheduled function is safe to run twice.
- **Notifications are read through functions only**, and their text is made from templates: no
  member's message or note is ever copied into one.

`supabase/tests/010_security_model.sql` fails if a new table lacks RLS, a client role gains a
table-wide write grant, or a definer function forgets its `search_path`.

## Where the schema differs from the plan's SQL, and why

| Plan | Here | Reason |
| --- | --- | --- |
| Photo and prompt policies `for all` | Members read; servers write | A member could approve their own moderation status |
| Partner event policy allows any update | No client writes to events | A partner could approve their own event |
| `events.picks_close_at` generated column | Set by trigger | The expression isn't immutable, so Postgres rejects it |
| Guard trigger checks `auth.role()` | Checks `current_user` | It would also block the server's own definer functions |
| `is_staff` before `staff_roles` | Reordered | It didn't compile |
| Unique `(key, city_code)` on flags | `nulls not distinct` | Two global rows for one flag were possible |
| Random tokens in base64 | URL-safe alphabet | Share links broke on `+` and `/` |
| Idempotency key alone | Scoped to user and endpoint | One member could replay another's response |
| Share links readable by both on a date | Owner only | A safety link would be visible to the other person |
| Held messages hidden | Visible to the sender | The sender would see their message vanish |
| Plain foreign keys to the member | Set null on money and reports | Hard deletion at 30 days would fail |
| Storage policies allow update and delete | No update; no delete once registered | A moderated photo could be swapped |
| Member uploads the selfie | Server writes it | It would defeat the face match |
| Phone number can change | Fixed once confirmed | Waitlist admission and under-age blocks are keyed on it |
| The uploaded photo is the profile photo | A checked, metadata-free copy under `{user}/checked/` | A member could swap the file between the check and the record |
| Photos may be HEIC | JPEG and WebP only | The function can't remove location data from HEIC; the app must convert first |

## Other choices where the plan was silent or could not be followed

- `accept_consents` needs a signed-in user, so consent is recorded straight after the OTP rather
  than before it. The app must still show the notice first. Joining the waitlist and redeeming a
  code are refused until consent is recorded.
- Added `check_code` (validate a code while signed out), `create_invite`, `match_run_pool` and
  `match_runs.settled_at`.
- Members can't change their phone number. The SMS hook refuses the code, and a trigger refuses
  the change. Support can do it in SQL with `set local mila.allow_phone_change = 'on'`.
- `Idempotency-Key` is read by `verification-start`. The other functions can safely be repeated:
  photo uploads are keyed on the photo id and verification results on the provider reference.
- Added `contains_contact_details` as a prompt error: phone numbers, handles and links are refused.
- Photos that aren't checked automatically are reviewed with the profile, not one by one. Set
  `app_config.photo_auto_moderation` to `true` when Rekognition is switched on.
- An under-21 result deletes the account while the member is still in the app. The app should show
  the age message when its session stops working straight after verification.

## Open items

- No verification provider is chosen. Only the `sandbox` stand-in exists; production refuses it.
- `pg_net` leaves its request queue and responses readable by any database login, and their
  privileges can't be changed by the database owner. The queue holds only signed calls (above), and
  the function responses hold counts.
- FCM has never been called for real; `_shared/fcm.ts` runs against the stand-in only.
- Rekognition, OpenAI embeddings and MSG91 have never been called for real. In particular the
  Rekognition label names in `_shared/moderation.ts` need checking against live responses.
- The plan asks for a 15-minute lock after 5 wrong codes for a number. Supabase's auth hooks
  can't see failed attempts, so only Auth's per-IP verification limit applies today.
- The plan's voice-call fallback for codes is not built.
