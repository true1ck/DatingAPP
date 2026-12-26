# DatingAPP

A curated dating app: a few introductions a week, verified members, booked first dates.
"Mila" is a placeholder name.

| Folder | What it is |
| --- | --- |
| `apps/mobile` | Flutter member app |
| `apps/web` | Next.js public pages, partner dashboard and staff tool |
| `supabase` | Postgres schema, row-level security, Edge Functions, database tests |
| `services/engine` | Python matching engine |
| `deploy` | Single-host production install, backups and updates |
| `packages` | Generated database types and shared copy |

To try it with sample data, on a Mac or in a GitHub Codespace, see
[docs/runbooks/try.md](docs/runbooks/try.md).

To run it for real members, follow [docs/runbooks/production.md](docs/runbooks/production.md). To
develop, start with [docs/runbooks/environments.md](docs/runbooks/environments.md). The plan the
code follows is linked from [docs/README.md](docs/README.md). For the app stores, see
[docs/runbooks/publishing.md](docs/runbooks/publishing.md).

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
npm audit --audit-level=high && node scripts/deps/audit.mjs   # known vulnerabilities
```

The engine has its own checks: [services/engine/README.md](services/engine/README.md).
Building and releasing the app: [apps/mobile/README.md](apps/mobile/README.md).

## Where things stand

Sign-up through verification and review, introductions, booking, chat, date-day safety, events,
payments, privacy requests, the staff and partner sites and the single-host install are built.
GitHub checks the database, server and browser journeys, the Android release build, the iPhone
compile, and an install from nothing with backup, restore and update. Rounds of end-user testing
come next.

Not proven: real SMS, email, push, payment and identity vendors (only stand-ins so far), real
Android and iOS devices, and the runbook on a real Ubuntu host.
