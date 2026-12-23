"""Saves a run in one transaction."""

from __future__ import annotations

from collections.abc import Sequence
from datetime import date

from psycopg.types.json import Jsonb

from .config import Params
from .db import Connection, rows
from .model import Pool
from .pipeline import Proposal


class AlreadyRun(Exception):
    def __init__(self, run_id: str) -> None:
        super().__init__(f"already run: {run_id}")
        self.run_id = run_id


def _lock(conn: Connection, city: str) -> None:
    conn.execute("select pg_advisory_xact_lock(hashtext('mila-run:' || %s))", (city,))


def write_weekly(
    conn: Connection,
    pool: Pool,
    proposal: Proposal,
    params: Params,
    kind: str,
    week_start: date,
    notes: Sequence[tuple[str, str]],
    test: bool = False,
) -> str:
    """`notes` holds (note_for_a, note_for_b) for each of proposal.pairs."""
    city = pool.city_code
    with conn.transaction():
        _lock(conn, city)
        if kind == "weekly":
            existing = rows(
                conn,
                "select id::text as id from public.match_runs where city_code = %s "
                "and kind = 'weekly' and week_start = %s and status <> 'failed'",
                (city, week_start),
            )
            if existing:
                raise AlreadyRun(existing[0]["id"])
        conn.execute("select public.cancel_stale_intros(%s, %s, %s)", (city, week_start, test))
        run_id: str = rows(
            conn,
            """
            insert into public.match_runs (city_code, kind, week_start, params, pool_size,
              pairs_considered, pairs_proposed, status, finished_at)
            values (%s, %s, %s, %s, %s, %s, %s, 'proposed', now())
            returning id::text as id
            """,
            (
                city,
                kind,
                week_start,
                # Marked, so that the drop watch looks past it.
                Jsonb(params.to_json() | ({"test": True} if test else {})),
                len(pool.members),
                proposal.considered,
                len(proposal.pairs),
            ),
        )[0]["id"]

        with conn.cursor() as cursor:
            cursor.executemany(
                "insert into public.match_run_pool (run_id, user_id) values (%s, %s)",
                [(run_id, m.id) for m in pool.members],
            )
            cursor.executemany(
                """
                insert into public.pair_scores
                  (run_id, a_id, b_id, score_ab, score_ba, mutual, final, parts)
                values (%s, %s, %s, %s, %s, %s, %s, %s)
                """,
                [
                    (
                        run_id,
                        p.a_id,
                        p.b_id,
                        p.score_ab,
                        p.score_ba,
                        p.mutual,
                        p.final,
                        Jsonb(p.parts),
                    )
                    for p in proposal.scored
                ],
            )
            cursor.executemany(
                """
                insert into public.introductions (run_id, city_code, a_id, b_id, source,
                  status, is_explore, note_for_a, note_for_b, final_score)
                values (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
                on conflict do nothing
                """,
                [
                    (
                        run_id,
                        city,
                        p.a_id,
                        p.b_id,
                        "weekly" if kind == "weekly" else "manual",
                        "proposed" if pool.require_review else "approved",
                        p.is_explore,
                        note_a,
                        note_b,
                        p.final,
                    )
                    for p, (note_a, note_b) in zip(proposal.pairs, notes, strict=True)
                ],
            )
        for member in proposal.narrow_musts:
            conn.execute(
                "select public.enqueue_notification(%s, 'musts_too_narrow', '{}', 'in_app')",
                (member,),
            )
    return run_id


def write_event(
    conn: Connection,
    pool: Pool,
    event_id: str,
    pairs: Sequence[tuple[str, str]],
    note: str,
) -> str:
    """Event introductions need no review: they are sent in the same transaction."""
    with conn.transaction():
        _lock(conn, pool.city_code)
        existing = rows(
            conn,
            "select id::text as id from public.match_runs "
            "where kind = 'event' and params ->> 'event_id' = %s and status <> 'failed'",
            (event_id,),
        )
        if existing:
            raise AlreadyRun(existing[0]["id"])
        run_id: str = rows(
            conn,
            """
            insert into public.match_runs (city_code, kind, params, pool_size,
              pairs_considered, pairs_proposed, status, finished_at)
            values (%s, 'event', %s, %s, %s, %s, 'approved', now())
            returning id::text as id
            """,
            (
                pool.city_code,
                Jsonb({"event_id": event_id}),
                len(pool.members),
                len(pairs),
                len(pairs),
            ),
        )[0]["id"]
        with conn.cursor() as cursor:
            cursor.executemany(
                """
                insert into public.introductions (run_id, city_code, a_id, b_id, source,
                  status, note_for_a, note_for_b)
                values (%s, %s, %s, %s, 'event', 'approved', %s, %s)
                on conflict do nothing
                """,
                [(run_id, pool.city_code, a, b, note, note) for a, b in pairs],
            )
        conn.execute("select public.send_drop(%s)", (run_id,))
    return run_id


def write_failure(
    conn: Connection, city: str, kind: str, params: Params, error: str, test: bool = False
) -> None:
    conn.execute(
        "insert into public.match_runs (city_code, kind, params, status, finished_at, error) "
        "values (%s, %s, %s, 'failed', now(), %s)",
        (city, kind, Jsonb(params.to_json() | ({"test": True} if test else {})), error[:500]),
    )
