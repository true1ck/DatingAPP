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

With `SMS_DRY_RUN=true` sign-in codes are printed in the function log
(`docker logs supabase_edge_runtime_mila`). Sign-in mail lands in Mailpit at
<http://127.0.0.1:54324>. After changing `config.toml`, run `npm run db:stop && npm run db:start`.

## A new hosted project

1. Create it in `ap-south-1`. Then:

   ```sh
   npx supabase link --project-ref <ref>
   npx supabase db push --include-seed   # seed.sql is reference data and safe to re-run
   npx supabase functions deploy
   ```

2. Function secrets: `npx supabase secrets set --env-file <file>`, using the names in
   `supabase/functions/.env.example`. Generate new random values. **Never set `SMS_DRY_RUN` in
   production**: it logs codes instead of sending them.
3. Auth settings in the dashboard (they are not all taken from `config.toml`):
   - Phone sign-in on, confirmations on, **OTP expiry 600 seconds**, resend after 30 seconds. A
     provider has to be selected; the hook replaces it.
   - Send SMS hook: the `auth-send-sms` function. Its secret is `SEND_SMS_HOOK_SECRET`.
   - No test phone numbers in production.
   - Email: confirmations **on**, site URL and redirect URL (`https://<web>/auth/callback`).
     Set up SMTP; the built-in sender is for testing only.
4. MSG91 needs a DLT-registered sender and template before any real code can be sent.
5. Let the database call the scheduled functions (embeddings, file purge). In the SQL editor,
   with the same value as the `CRON_SECRET` function secret:

   ```sql
   select vault.create_secret('https://<ref>.supabase.co', 'project_url');
   select vault.create_secret('<CRON_SECRET>', 'cron_secret');
   ```

6. Production must not use `VERIFICATION_PROVIDER=sandbox`. No real provider adapter exists yet.

## The matching engine (Render)

`render.yaml` describes a web service for runs started from the admin tool and a cron job for
Wednesday 23:00 IST. Apply it as a Blueprint in Render, then set in the dashboard:

| Variable | Value |
| --- | --- |
| `DATABASE_URL` | The project's **session pooler** connection string. It has full access: treat it like the service key |
| `ENGINE_SECRET` | A new random value, at least 32 characters |
| `ANTHROPIC_API_KEY` | For model-written notes |
| `NOTE_MODEL` | The model ID that writes them (the plan calls for Claude Haiku). Without both, the template is used |

Then give the functions the same secret and the service's address:

```sh
npx supabase secrets set ENGINE_URL=https://<service>.onrender.com ENGINE_SECRET=<value>
```

Event introductions and the Thursday jobs run from the database, so step 5 above must be done.
Each city also needs `weekly_matching_open`:
`update public.cities set weekly_matching_open = true where code = 'blr';`

Members can't answer an introduction yet, so don't open a real city before milestone 4. When it
ships, set `count_ignored_intros` to `true` in `app_config`.

On a drop day, review at `/admin/matches` before 19:30 IST. Unreviewed pairs are held, and approved
ones go out at 20:00. If the 20:00 job didn't run, use "Send approved now".

## People

Staff and partner users are invited, never self-registered. Create the account from the dashboard
(Authentication, invite user), then add the role by **user id**, not by looking up an email:

```sql
insert into public.staff_roles (user_id, role) values ('<user id>', 'owner');
```

To open a city: `update public.cities set is_open = true where code = 'blr';`
