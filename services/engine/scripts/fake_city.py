"""Fills a database with made-up active members, to try the engine and the review tool.

    DATABASE_URL=postgresql://postgres:postgres@127.0.0.1:54322/postgres \
      python scripts/fake_city.py --city blr --size 200

Phone numbers start +9100, which no real person can hold. It refuses a database
that isn't on this machine unless --allow-remote is passed (staging only).
"""

from __future__ import annotations

import argparse
import json
import os
import random
import sys
import uuid
from pathlib import Path

from psycopg.conninfo import conninfo_to_dict

sys.path[:0] = [str(Path(__file__).parents[1]), str(Path(__file__).parents[1] / "tests")]

from synth import synthetic_city

from mila_engine.db import Connection, connect, rows

LOCAL_HOSTS = {"localhost", "127.0.0.1", "::1", "host.docker.internal"}
NAMES = {
    "woman": ("Asha", "Divya", "Meera", "Nisha", "Priya", "Riya", "Sana", "Tara"),
    "man": ("Arjun", "Bala", "Chetan", "Eshan", "Imran", "Karan", "Nikhil", "Rahul"),
}
JOBS = ["Designer", "Engineer", "Teacher", "Doctor", "Consultant", "Founder", "Analyst"]


def is_local(url: str) -> bool:
    hosts = str(conninfo_to_dict(url).get("host", "")).split(",")
    return all(h in LOCAL_HOSTS or h.startswith("/") for h in hosts)


def seed(conn: Connection, city: str, size: int, rng_seed: int) -> None:
    rng = random.Random(rng_seed)
    areas = [
        r["id"]
        for r in rows(
            conn,
            "select id::text as id from public.areas where city_code = %s order by name",
            (city,),
        )
    ]
    if not areas:
        raise SystemExit(f"no areas for {city!r}: is the seed data loaded?")
    prompts = [r["id"] for r in rows(conn, "select id from public.prompts where is_active")]
    notice = rows(conn, "select public.cfg('consent_notice_version') #>> '{}' as version")[0]
    taken = rows(
        conn,
        "select count(*)::int as n from auth.users where ltrim(phone, '+') like '9100%%'",
    )[0]["n"]

    pool = synthetic_city(size, seed=rng_seed)
    used_areas = sorted({m.area_id for m in pool.members if m.area_id})
    area_of = {name: areas[i % len(areas)] for i, name in enumerate(used_areas)}
    # Fresh ids, so that seeding twice adds members rather than colliding.
    ids = {m.id: str(uuid.uuid4()) for m in pool.members}

    with conn.transaction():
        conn.execute(
            "update public.cities set is_open = true, weekly_matching_open = true where code = %s",
            (city,),
        )
        with conn.cursor() as cursor:
            cursor.executemany(
                """
                insert into auth.users (id, instance_id, aud, role, phone, phone_confirmed_at)
                values (%s, '00000000-0000-0000-0000-000000000000', 'authenticated',
                        'authenticated', %s, now())
                """,
                [(ids[m.id], f"9100{taken + i:08d}") for i, m in enumerate(pool.members)],
            )
            cursor.executemany(
                """
                update public.profiles set onboarding_state = 'active', first_name = %s,
                  gender = %s, interested_in = %s::public.gender[], city_code = %s,
                  area_id = %s,
                  birth_date = (now() - make_interval(years => %s, months => 1))::date,
                  intent = %s, job_title = %s, height_cm = %s, languages = %s, religion = %s,
                  diet = %s, smoking = %s, drinking = %s, has_children = %s, wants_children = %s,
                  is_reviewed = true, profile_submitted_at = now()
                where id = %s
                """,
                [
                    (
                        rng.choice(NAMES[m.gender]),
                        m.gender,
                        sorted(m.interested_in),
                        city,
                        area_of[m.area_id or used_areas[0]],
                        m.age,
                        m.intent,
                        rng.choice(JOBS),
                        m.height_cm,
                        sorted(m.languages),
                        m.religion,
                        m.diet,
                        m.smoking,
                        m.drinking,
                        m.has_children,
                        m.wants_children,
                        ids[m.id],
                    )
                    for m in pool.members
                ],
            )
            cursor.executemany(
                "insert into public.consents (user_id, purpose, notice_version, granted) "
                "values (%s, 'core_service', %s, true)",
                [(ids[m.id], notice["version"]) for m in pool.members],
            )
            answers = []
            for m in pool.members:
                for question_id, answer in m.answers.items():
                    vector = written = None
                    if answer.embedding is not None:
                        # Spread the short fake vector over the real column's width.
                        padding = [0.0] * (1536 - len(answer.embedding))
                        vector = json.dumps([*answer.embedding, *padding])
                        written = "A made-up answer, long enough to pass the length check."
                    answers.append(
                        (
                            ids[m.id],
                            question_id,
                            None if written else list(answer.choice_ids),
                            written,
                            vector,
                        )
                    )
            cursor.executemany(
                "insert into public.interview_answers "
                "(user_id, question_id, choice_ids, written, embedding, embedded_at) "
                "values (%s, %s, %s, %s, %s::extensions.vector, now())",
                answers,
            )
            cursor.executemany(
                "insert into public.preferences (user_id, attribute, importance, value) "
                "values (%s, %s, %s, %s)",
                [
                    (ids[m.id], p.attribute, p.importance, json.dumps(p.value))
                    for m in pool.members
                    for p in m.preferences.values()
                ],
            )
            cursor.executemany(
                "insert into public.profile_prompts "
                "(user_id, prompt_id, answer, position, moderation) "
                "values (%s, %s, %s, %s, 'approved')",
                [
                    (ids[m.id], prompt, "A made-up answer for trying things out.", position)
                    for m in pool.members
                    for position, prompt in enumerate(rng.sample(prompts, min(2, len(prompts))))
                ],
            )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--city", default="blr")
    parser.add_argument("--size", type=int, default=200)
    parser.add_argument("--seed", type=int, default=7)
    parser.add_argument("--allow-remote", action="store_true")
    args = parser.parse_args()
    url = os.environ.get("DATABASE_URL")
    if not url:
        parser.error("DATABASE_URL is not set")
    if not is_local(url) and not args.allow_remote:
        parser.error("refusing a database that is not on this machine (see --allow-remote)")
    with connect(url) as conn:
        seed(conn, args.city, args.size, args.seed)
    print(f"added {args.size} members to {args.city}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
