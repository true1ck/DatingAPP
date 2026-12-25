"""Runs the engine: python -m mila_engine.run --city blr --kind weekly

The weekly run is started by the database (start_weekly_runs) through the HTTP
API; this command line is for running by hand. --test matches test members only.
"""

from __future__ import annotations

import argparse
import json
import logging
import random
import sys
from collections.abc import Sequence
from datetime import date, datetime
from typing import Any
from zoneinfo import ZoneInfo

import anthropic

from .config import Params, Settings
from .db import Connection, connect, rows
from .events import event_note, event_pairs
from .notes import NoteJob, NoteWriter
from .pipeline import Proposal, propose
from .pool import load_event_pool, load_members, load_params, load_questions, load_weekly_pool
from .report import report
from .writer import (
    AlreadyRun,
    end_run,
    start_run,
    write_event,
    write_event_failure,
    write_failure,
    write_weekly,
)

log = logging.getLogger("mila_engine")
IST = ZoneInfo("Asia/Kolkata")


def drop_date(conn: Connection, city: str, now: datetime) -> date:
    """The date of the city's next weekly round, by the staff settings."""
    day: date = rows(conn, "select public.weekly_drop_date(%s, %s) as day", (city, now))[0]["day"]
    return day


def note_writer(settings: Settings, params: Params) -> NoteWriter:
    client = None
    if settings.anthropic_api_key and settings.note_model:
        client = anthropic.Anthropic(
            api_key=settings.anthropic_api_key, timeout=20.0, max_retries=2
        )
    elif settings.anthropic_api_key:
        log.warning("NOTE_MODEL is not set: notes come from the template")
    return NoteWriter(client, settings.note_model or "", params.note_max_chars)


def _jobs(proposal: Proposal, members: dict[str, Any]) -> list[NoteJob]:
    """Two jobs per pair: the note for a, then the note for b."""
    jobs = []
    for pair in proposal.pairs:
        a, b = members[pair.a_id], members[pair.b_id]
        jobs.append(NoteJob(a, b, pair.parts["ab"]))
        jobs.append(NoteJob(b, a, pair.parts["ba"]))
    return jobs


def run_weekly(
    conn: Connection,
    settings: Settings,
    city: str,
    kind: str = "weekly",
    rng: random.Random | None = None,
    now: datetime | None = None,
    test: bool = False,
) -> dict[str, Any]:
    if test and kind != "manual":
        raise ValueError("only a manual run can be a test run")
    params = load_params(conn)
    week_start = drop_date(conn, city, now or datetime.now(IST))
    # Held for the whole run: two at once would each count the week as empty.
    lock = f"mila-city:{city}"
    if not rows(conn, "select pg_try_advisory_lock(hashtext(%s)) as got", (lock,))[0]["got"]:
        return {"busy": True}
    run_id: str | None = None
    try:
        run_id = start_run(conn, city, kind, week_start, params, test)
        pool = load_weekly_pool(conn, city, week_start, test)
        proposal = propose(pool, params, rng or random.Random(f"{city}-{week_start}"))
        writer = note_writer(settings, params)
        texts = writer.write_all(_jobs(proposal, {m.id: m for m in pool.members}), pool.questions)
        notes = list(zip(texts[::2], texts[1::2], strict=True))
        write_weekly(conn, run_id, pool, proposal, kind, week_start, notes, test)
    except AlreadyRun as existing:
        return {"run_id": existing.run_id, "already_run": True}
    except Exception as error:
        # The type only: database errors can quote rows.
        write_failure(conn, run_id, city, kind, week_start, params, type(error).__name__, test)
        raise
    finally:
        if run_id is not None:
            end_run(conn, run_id)
        conn.execute("select pg_advisory_unlock(hashtext(%s))", (lock,))
    return {
        "run_id": run_id,
        "week_start": week_start.isoformat(),
        "pool": len(pool.members),
        "considered": proposal.considered,
        "proposed": len(proposal.pairs),
        "model_notes": writer.from_model,
    }


def run_event(conn: Connection, settings: Settings, event_id: str) -> dict[str, Any]:
    params = load_params(conn)
    try:
        pool, picks, title = load_event_pool(conn, event_id)
        pairs = event_pairs(pool, picks)
        note = event_note(title, params.note_max_chars)
        run_id = write_event(conn, pool, event_id, pairs, note)
    except AlreadyRun as existing:
        return {"run_id": existing.run_id, "already_run": True}
    except Exception as error:
        write_event_failure(conn, event_id, type(error).__name__)
        raise
    return {"run_id": run_id, "proposed": len(pairs)}


def rewrite_notes(conn: Connection, settings: Settings, intro_ids: Sequence[str]) -> dict[str, Any]:
    """New notes for introductions that haven't been sent."""
    params = load_params(conn)
    found = rows(
        conn,
        """
        select i.id::text as id, i.a_id::text as a, i.b_id::text as b, s.parts,
          -- Their words go to a model only once both have agreed.
          public.has_core_consent(i.a_id) and public.has_core_consent(i.b_id) as agreed
        from public.introductions i
        left join public.pair_scores s
          on s.run_id = i.run_id and s.a_id = i.a_id and s.b_id = i.b_id
        where i.id = any (%s::uuid[]) and i.sent_at is null
          and i.status in ('proposed', 'approved', 'held')
        """,
        (list(intro_ids),),
    )
    # Said back, so that the desk can tell why nothing was written.
    not_agreed = sum(not r["agreed"] for r in found)
    found = [r for r in found if r["agreed"]]
    members = {
        m.id: m for m in load_members(conn, sorted({x for r in found for x in (r["a"], r["b"])}))
    }
    jobs = []
    for r in found:
        parts = r["parts"] or {}
        jobs.append(NoteJob(members[r["a"]], members[r["b"]], parts.get("ab", {})))
        jobs.append(NoteJob(members[r["b"]], members[r["a"]], parts.get("ba", {})))
    writer = note_writer(settings, params)
    texts = writer.write_all(jobs, load_questions(conn))
    with conn.transaction():
        for r, note_a, note_b in zip(found, texts[::2], texts[1::2], strict=True):
            # New words need a new look. A held pair stays held until a person lifts it.
            conn.execute(
                "update public.introductions set note_for_a = %s, note_for_b = %s, "
                "status = case when status = 'held' then status else 'proposed' end, "
                "reviewed_by = case when status = 'held' then reviewed_by end, "
                "reviewed_at = case when status = 'held' then reviewed_at end "
                "where id = %s and sent_at is null",
                (note_a, note_b, r["id"]),
            )
    return {"rewritten": len(found), "not_agreed": not_agreed, "model_notes": writer.from_model}


def open_cities(conn: Connection) -> list[str]:
    return [
        r["code"]
        for r in rows(
            conn, "select code from public.cities where weekly_matching_open order by code"
        )
    ]


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Run the matching engine.")
    where = parser.add_mutually_exclusive_group(required=True)
    where.add_argument("--city")
    where.add_argument("--all-open", action="store_true", help="every city with weekly matching")
    where.add_argument("--event-id")
    parser.add_argument("--kind", choices=("weekly", "manual"), default="weekly")
    parser.add_argument("--test", action="store_true", help="test members only (--kind manual)")
    args = parser.parse_args(argv)
    if args.test and (args.kind != "manual" or args.event_id):
        parser.error("--test goes with --kind manual")

    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    settings = Settings.from_env()
    failed = False
    try:
        with connect(settings.database_url) as conn:
            if args.event_id:
                print(json.dumps(run_event(conn, settings, args.event_id)))
                return 0
            for city in open_cities(conn) if args.all_open else [args.city]:
                try:
                    result = run_weekly(conn, settings, city, args.kind, test=args.test)
                    print(json.dumps({"city": city, **result}))
                except Exception as error:
                    # One city's failure must not stop the others.
                    log.error("run failed for %s: %s", city, type(error).__name__)
                    report(error, "run", settings.sentry_dsn)
                    failed = True
    except Exception as error:
        report(error, "run", settings.sentry_dsn)
        raise
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
