# Environments

`dev` is the local Supabase stack. `staging` and `prod` are separate Supabase projects in Mumbai
(`ap-south-1`); neither exists yet.

## Local

Needs Docker, Node 22, Deno 2, Python 3.12 and Flutter 3.50.

```sh
npm ci
cp supabase/.env.example supabase/.env
cp supabase/functions/.env.example supabase/functions/.env
npm run db:start
npm run db:test
```

`supabase start` prints the URL and publishable key. Put them in `apps/web/.env.local` (from
`.env.example`) and `apps/mobile/config/dev.json` (from `dev.example.json`). The Android emulator
reaches your machine as `10.0.2.2`.

```sh
npm run web:dev
cd apps/mobile && flutter run --flavor dev --dart-define-from-file=config/dev.json
```

To finish a verification locally, post a signed result to `verification-webhook`;
`scripts/e2e/onboarding.mjs` shows how.

The functions call stand-ins for the vendors. Start them before signing in; sign-in codes, alert
texts and alert mail are printed there (the end-to-end scripts start their own):

```sh
node tools/fakes/server.mjs
```

Sign-in mail from Auth lands in Mailpit at <http://127.0.0.1:54324>. After changing `config.toml`
or `supabase/functions/.env`, run `npm run db:stop && npm run db:start`.

### Stages and stand-ins

A server is production unless it says otherwise. Functions read `MILA_ENV`; only `local` and `ci`
may use a stand-in, and only with both `ALLOW_STAND_INS=yes` and that vendor's
`STAND_IN_SMS`, `STAND_IN_EMAIL` or `STAND_IN_VERIFICATION` set to `yes`. Otherwise a
`*_BASE_URL` other than the vendor's own is refused and `VERIFICATION_PROVIDER=sandbox` answers
503. The database follows the same rule through the `mila.env` setting, which only changes what
`get_public_config` reports. It takes a superuser to set; locally:

```sh
docker exec supabase_db_mila psql -U supabase_admin -d postgres \
  -c "alter database postgres set mila.env = 'local'"
```

Phone numbers starting `+91 00` are test accounts and never meet real members.

## A new hosted project

1. Create it in `ap-south-1`. Then:

   ```sh
   npx supabase link --project-ref <ref>
   npx supabase db push --include-seed   # seed.sql is reference data and safe to re-run
   npx supabase functions deploy
   ```

2. Function secrets: `npx supabase secrets set --env-file <file>`, using the names in
   `supabase/functions/.env.example`. Generate new random values. **Leave out `MILA_ENV`,
   `ALLOW_STAND_INS`, every `STAND_IN_*` and every `*_BASE_URL`**: they are for `local` and `ci`.
3. Auth settings in the dashboard (they are not all taken from `config.toml`):
   - Phone sign-in on, confirmations on, **OTP expiry 600 seconds**, resend after 30 seconds. A
     provider has to be selected; the hook replaces it.
   - Send SMS hook: the `auth-send-sms` function. Its secret is `SEND_SMS_HOOK_SECRET`.
   - No test phone numbers in production.
   - Email: confirmations **on**, site URL and redirect URL (`https://<web>/auth/callback`).
     Set up SMTP; the built-in sender is for testing only.
4. MSG91 needs a DLT-registered sender and template before any real code can be sent.
5. Let the database call the scheduled functions (notifications, weekly matching, event
   matching, alerts, embeddings, file purge). Nothing scheduled works without this. In the SQL
   editor, with the same value as the `CRON_SECRET` function secret:

   ```sql
   select vault.create_secret('https://<ref>.supabase.co', 'project_url');
   select vault.create_secret('<CRON_SECRET>', 'cron_secret');
   ```

6. `VERIFICATION_PROVIDER=sandbox` does not work in production. No real provider adapter exists
   yet, so verification answers 503 there.
7. Alerts: set at least one of `ALERT_WEBHOOK_URL` (Slack-compatible), `ONCALL_PHONES` (needs the
   DLT-approved `MSG91_ALERT_TEMPLATE_ID`, whose only variable is `kind`) or `ONCALL_EMAILS` (needs
   `RESEND_API_KEY` and `EMAIL_FROM`). A P0 repeats every 5 minutes, 12 times, until someone calls
   `admin_ack_alert`.
8. Give the engine its own database password, then use that role in its connection string:

   ```sql
   alter role mila_engine password '<random, at least 32 characters>';
   ```

9. Push and SMS. `FCM_SERVICE_ACCOUNT` is the Firebase service account file (JSON, or base64 of
   it). Without it nothing is pushed: notifications stay in the app, and only the ones that must
   not be missed go by SMS. Those need DLT-approved templates. The texts to register are the `sms`
   rows of `notification_templates`; then give each its MSG91 template id:

   ```sql
   select kind, body from public.notification_templates where channel = 'sms' order by kind;
   update public.notification_templates set dlt_template_id = '<template id>'
   where kind = '<kind>' and channel = 'sms';
   ```

   Until then a `sms_fallback_off` alert is raised when such a message can't get through.
   `email-send` uses `RESEND_API_KEY` and `EMAIL_FROM`.

The database runs `push-send` every ten seconds while something is due. One run takes at most
1,000 notifications, to stay within the function runtime's CPU limit; a drop of 10,000 goes out in
under two minutes.

## The matching engine (Render)

`render.yaml` describes a web service for runs started from the admin tool or the database, and a
cron job for Wednesday 23:00 IST. The database now starts the weekly run itself (from Wednesday
23:00 IST, retried hourly until Thursday 19:30), so the cron job is a spare: a second run for a
week does nothing. Apply it as a Blueprint in Render, then set in the dashboard:

| Variable | Value |
| --- | --- |
| `DATABASE_URL` | The project's **session pooler** connection string, as the `mila_engine` role. Through the pooler the user is `mila_engine.<ref>` (not yet tried on a hosted project) |
| `ENGINE_SECRET` | A new random value, at least 32 characters |
| `ANTHROPIC_API_KEY` | For model-written notes |
| `NOTE_MODEL` | The model ID that writes them (the plan calls for Claude Haiku). Without both, the template is used |

Then give the functions the same secret and the service's address:

```sh
npx supabase secrets set ENGINE_URL=https://<service>.onrender.com ENGINE_SECRET=<value>
```

The weekly run, event introductions and the Thursday jobs start from the database, so step 5 above
must be done.
Each city also needs `weekly_matching_open`:
`update public.cities set weekly_matching_open = true where code = 'blr';`

Members answer introductions in the app, and `count_ignored_intros` is on, so a member who leaves
two weeks unanswered is paused. Don't open a real city before the date steps that follow a mutual
yes are in place.

Before weekly matching opens, an owner or reviewer can introduce two approved members by hand with
`admin_create_intro(a_id, b_id, note_for_a, note_for_b)`. It applies the matching engine's hard
rules and counts toward each member's weekly limit.

Notes members send with a yes are held for review when they contain a word in
`app_config.note_review_terms` (a short starter list; edit it there). They show up in the
moderation queue as `note`.

`drop_watch` raises a warning on a drop day if a city has no run, has unreviewed pairs, or has not
sent after 20:00. To try the engine on test members only, start a manual run with `"test": true`
(or `python -m mila_engine.run --city blr --kind manual --test`).

On a drop day, review at `/admin/matches` before 19:30 IST. Unreviewed pairs are held, and approved
ones go out at 20:00. If the 20:00 job didn't run, use "Send approved now".

## People

Staff and partner users are invited, never self-registered. Create the account from the dashboard
(Authentication, invite user), then add the role by **user id**, not by looking up an email:

```sql
insert into public.staff_roles (user_id, role) values ('<user id>', 'owner');
```

To open a city: `update public.cities set is_open = true where code = 'blr';`
