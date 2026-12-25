# Matching engine

Proposes each city's weekly introductions (plan section 11). The database decides who is eligible
and which pairs are ruled out; this code scores and picks among them.

| Module | What it does |
| --- | --- |
| `pool.py`, `writer.py` | Read a city's members; save a run in one transaction |
| `filters.py` | Hard rules: orientation, every must of both people, never twice |
| `scoring.py` | Values, nice-to-haves, lifestyle, written answers, learned taste |
| `select.py` | Best pairs first within weekly limits, then fairness and exploration |
| `notes.py` | The "why you two" line, with rules and a template fallback |
| `events.py` | Mutual picks after an event |
| `api.py`, `run.py` | HTTP for `engine-trigger`; command line for the cron job |

The weights, limits, bar and exploration share are rows in `app_config`, so they change without a
deploy. Each run records the values it used.

## Run it locally

With the local Supabase stack up:

```sh
python3.12 -m venv .venv && . .venv/bin/activate
pip install -r requirements-dev.lock && pip install --no-deps -e .
export DATABASE_URL=postgresql://postgres:postgres@127.0.0.1:54322/postgres
python scripts/fake_city.py --size 200        # made-up members
python -m mila_engine.run --city blr --kind manual --test
```

The made-up members have `+91 00` numbers, so they are test accounts: a weekly run leaves them out
and only `--kind manual --test` matches them.

## Database role

The engine needs only the `mila_engine` role, which the migrations create with no password. It
reads the columns it scores with (no names, contact details or private tables) and writes runs,
pools, scores and introductions. `fake_city.py` creates accounts, so it needs the owner's URL.

```sh
psql "$DATABASE_URL" -c "alter role mila_engine password 'local-only'"
export DATABASE_URL=postgresql://mila_engine:local-only@127.0.0.1:54322/postgres
```

A query that reads a new table or column needs a grant for this role in a migration.
`npm run e2e:matching` runs the engine as `mila_engine`, so a missing grant fails there.

To let the admin tool start runs, also serve the API, with the `ENGINE_SECRET` the functions use:

```sh
ENGINE_SECRET=local-only-engine-secret uvicorn mila_engine.api:create_app --factory --host 0.0.0.0 --port 8100
```

With `SENTRY_DSN` set, unexpected errors and failed runs are sent to Sentry, scrubbed
(`report.py`; a database error's message is left out whole).

Set `ANTHROPIC_API_KEY` and `NOTE_MODEL` (the plan calls for a Claude Haiku model) for
model-written notes. Without both, every note comes from the template.

## Checks

```sh
ruff check . && ruff format --check . && mypy && pytest
npm run e2e:matching     # from the repository root, against the local stack
```

Dependencies are pinned in the two lock files. After editing `pyproject.toml`:

```sh
uv pip compile pyproject.toml --python-version 3.12 --generate-hashes -o requirements.lock
uv pip compile pyproject.toml --python-version 3.12 --extra dev -c requirements.lock --generate-hashes -o requirements-dev.lock
```
