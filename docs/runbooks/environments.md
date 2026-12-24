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

## Production

Production is one host running everything with Docker: see [production.md](production.md). That is
the path that is built and tested. A hosted Supabase project with the engine on a separate service
is possible, but it has not been tried, and the functions' secrets, Auth hooks, vault secrets and
scheduled jobs that the host's setup does would have to be done by hand.

## Scheduled jobs locally

The database calls the scheduled functions (notifications, weekly and event matching, alerts,
embeddings, file purge) only when the Vault secrets `project_url` and `cron_secret` exist; the
second is the value of `CRON_SECRET`. The production setup creates both.

## Matching

The day and time of the weekly introductions are settings (`drop_weekday` and `drop_time` on
`/admin/config`; Thursday 20:00 IST as they come), and everything below follows them. The database
starts the weekly run itself, from 21 hours before that time and retried hourly until the review
cut-off 30 minutes before it (Wednesday 23:00 until Thursday 19:30). Each city also needs
`weekly_matching_open`, on the same page.

Members answer introductions in the app, and `count_ignored_intros` is on, so a member who leaves
two weeks unanswered is paused.

Before weekly matching opens, an owner or reviewer can introduce two approved members by hand on
the staff site. It applies the matching engine's hard rules and counts toward each member's weekly
limit.

Notes members send with a yes are held for review when they contain a word in
`app_config.note_review_terms` (a short starter list). They show up in the moderation queue.

`drop_watch` raises a warning on a drop day if a city has no run, has unreviewed pairs, or has not
sent after the drop time. To try the engine on test members only, start a test run on the staff site (or
`python -m mila_engine.run --city blr --kind manual --test`).

On a drop day, review at `/admin/matches` before the cut-off. Unreviewed pairs are held, and
approved ones go out at the drop time. If they didn't, use "Send approved now".

