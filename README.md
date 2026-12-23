# DatingAPP

A curated dating app: a few introductions a week, verified members, booked first dates.
"Mila" is a placeholder name.

| Folder | What it is |
| --- | --- |
| `apps/mobile` | Flutter member app |
| `apps/web` | Next.js partner dashboard and admin tool |
| `supabase` | Postgres schema, row-level security, Edge Functions, database tests |
| `services/engine` | Python matching engine |
| `packages` | Generated database types and shared copy |

Start with [docs/runbooks/environments.md](docs/runbooks/environments.md). The plan the code
follows is linked from [docs/README.md](docs/README.md).

## Checks

```sh
npm run db:test && npm run db:lint                 # database
npm run functions:check && npm run functions:test  # Edge Functions
npm run web:lint && npm run web:typecheck && npm test -w apps/web && npm run web:build
npm run e2e:phone                                  # sign-in through the local stack
npm run e2e:onboarding                             # verification to an approved profile
npm run e2e:matching                               # a matching week with the real engine
npm run e2e:web                                    # needs the web app running too
cd apps/mobile && tool/gen.sh && flutter analyze && flutter test
```

The engine has its own checks: [services/engine/README.md](services/engine/README.md).
Building and releasing the app: [apps/mobile/README.md](apps/mobile/README.md).

## Where things stand

Built and tested on a local stack: the schema, sign-in and waitlist, verification through profile
review, and weekly and event matching with its review tool. Dates, payments, chat and the later
milestones are not started.

Screens have no final design yet: the app and web pages are plain placeholders until the new
design is ready. No staging project exists, so no milestone's acceptance criteria have been
checked in staging.
