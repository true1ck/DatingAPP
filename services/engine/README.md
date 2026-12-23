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
python -m mila_engine.run --city blr
```

To let the admin tool start runs, also serve the API, with the `ENGINE_SECRET` the functions use:

```sh
ENGINE_SECRET=local-only-engine-secret uvicorn mila_engine.api:create_app --factory --host 0.0.0.0 --port 8100
```

Set `ANTHROPIC_API_KEY` and `NOTE_MODEL` (the plan calls for a Claude Haiku model) for
model-written notes. Without both, every note comes from the template.

## Checks

```sh
ruff check . && ruff format --check . && mypy && pytest
npm run e2e:matching     # from the repository root, against the local stack
```

Dependencies are pinned in the two lock files. After editing `pyproject.toml`:

```sh
uv pip compile pyproject.toml --python-version 3.12 -o requirements.lock
uv pip compile pyproject.toml --python-version 3.12 --extra dev -c requirements.lock -o requirements-dev.lock
```
