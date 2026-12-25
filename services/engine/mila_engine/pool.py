"""Loads a city's members. Who is eligible is decided in SQL (0015)."""

from __future__ import annotations

import json
from collections.abc import Sequence
from datetime import date

from .config import Params
from .db import Connection, rows
from .model import Answer, Member, Option, Pool, Preference, Question, pair_key


def load_params(conn: Connection) -> Params:
    found = rows(conn, "select key, value from public.app_config")
    return Params.from_config({r["key"]: r["value"] for r in found})


def load_questions(conn: Connection) -> dict[str, Question]:
    found = rows(
        conn,
        "select id, kind, question, options from public.interview_questions where is_active",
    )
    return {
        r["id"]: Question(
            id=r["id"],
            kind=r["kind"],
            text=r["question"],
            options=tuple(
                Option(o["id"], o["label"], o.get("ordinal"), bool(o.get("any")))
                for o in r["options"] or []
            ),
        )
        for r in found
    }


def load_members(conn: Connection, ids: Sequence[str]) -> list[Member]:
    ids = list(ids)
    members: dict[str, Member] = {}
    for r in rows(
        conn,
        """
        select p.id::text as id, p.gender::text as gender,
               p.interested_in::text[] as interested_in,
               date_part('year', age(p.birth_date))::int as age, p.area_id::text as area_id,
               p.intent::text as intent, p.height_cm, p.languages, p.religion, p.diet,
               p.smoking, p.drinking, p.has_children, p.wants_children,
               p.reliability::float8 as reliability,
               greatest(0, floor(extract(epoch from now()
                 - coalesce(p.last_intro_at, p.profile_submitted_at, p.created_at))
                 / 604800))::int as weeks_since_intro,
               public.has_upcoming_date(p.id) as has_upcoming_date
        from public.profiles p
        where p.id = any (%s::uuid[]) and p.gender is not null and p.birth_date is not null
        """,
        (ids,),
    ):
        members[r["id"]] = Member(
            id=r["id"],
            gender=r["gender"],
            interested_in=frozenset(r["interested_in"]),
            age=r["age"],
            area_id=r["area_id"],
            intent=r["intent"],
            height_cm=r["height_cm"],
            languages=frozenset(r["languages"]),
            religion=r["religion"],
            diet=r["diet"],
            smoking=r["smoking"],
            drinking=r["drinking"],
            has_children=r["has_children"],
            wants_children=r["wants_children"],
            reliability=r["reliability"],
            weeks_since_intro=r["weeks_since_intro"],
            has_upcoming_date=r["has_upcoming_date"],
        )

    for r in rows(
        conn,
        """
        select user_id::text as user_id, question_id, choice_ids, scale_value, written,
               embedding::text as embedding
        from public.interview_answers where user_id = any (%s::uuid[])
        """,
        (ids,),
    ):
        if r["user_id"] in members:
            members[r["user_id"]].answers[r["question_id"]] = Answer(
                choice_ids=tuple(r["choice_ids"] or ()),
                scale_value=r["scale_value"],
                written=r["written"],
                embedding=tuple(json.loads(r["embedding"])) if r["embedding"] else None,
            )

    for r in rows(
        conn,
        """
        select user_id::text as user_id, attribute, importance::text as importance, value
        from public.preferences where user_id = any (%s::uuid[])
        """,
        (ids,),
    ):
        if r["user_id"] in members:
            members[r["user_id"]].preferences[r["attribute"]] = Preference(
                r["attribute"], r["importance"], r["value"]
            )

    for r in rows(
        conn,
        """
        select pp.user_id::text as user_id, q.question, pp.answer
        from public.profile_prompts pp join public.prompts q on q.id = pp.prompt_id
        where pp.user_id = any (%s::uuid[]) and pp.moderation = 'approved'
        order by pp.position
        """,
        (ids,),
    ):
        if r["user_id"] in members:
            members[r["user_id"]].prompts.append((r["question"], r["answer"]))
    return [members[i] for i in ids if i in members]


def load_history(conn: Connection, members: Sequence[Member]) -> None:
    """Fills liked, passed and responses from past answers and date feedback."""
    by_id = {m.id: m for m in members}
    ids = list(by_id)
    for r in rows(
        conn,
        """
        select r.user_id::text as user_id, r.kind::text as kind,
               r.pass_reason::text as reason,
               (case when i.a_id = r.user_id then i.b_id else i.a_id end)::text as other
        from public.intro_responses r join public.introductions i on i.id = r.intro_id
        where r.user_id = any (%s::uuid[])
        """,
        (ids,),
    ):
        member = by_id[r["user_id"]]
        member.responses += 1
        if r["kind"] == "yes":
            member.liked.append(r["other"])
        elif r["reason"]:
            member.passed.append((r["reason"], r["other"]))

    for r in rows(
        conn,
        """
        select f.user_id::text as user_id,
               (case when i.a_id = f.user_id then i.b_id else i.a_id end)::text as other
        from public.feedback f
        join public.dates d on d.id = f.date_id
        join public.introductions i on i.id = d.intro_id
        where f.meet_again = 'yes' and f.user_id = any (%s::uuid[])
        """,
        (ids,),
    ):
        by_id[r["user_id"]].liked.append(r["other"])


def _same_gender(conn: Connection, city: str) -> bool:
    found = rows(
        conn,
        """
        select enabled from public.feature_flags
        where key = 'same_gender_intros' and (city_code = %s or city_code is null)
        order by city_code nulls last limit 1
        """,
        (city,),
    )
    return bool(found and found[0]["enabled"])


def load_weekly_pool(conn: Connection, city: str, week_start: date, test: bool = False) -> Pool:
    """One world per run: real members, or with `test` only test members."""
    city_row = rows(conn, "select require_pair_review from public.cities where code = %s", (city,))
    if not city_row:
        raise ValueError(f"unknown city {city!r}")
    ids = [
        r["id"]
        for r in rows(
            conn,
            "select id::text as id from public.profiles "
            "where city_code = %s and is_test = %s and public.in_matching_pool(id)",
            (city, test),
        )
    ]
    members = load_members(conn, ids)
    load_history(conn, members)
    by_id = {m.id: m for m in members}
    for r in rows(
        conn,
        "select u.id::text as id, public.week_load(u.id, %s) as n from unnest(%s::uuid[]) as u(id)",
        (week_start, ids),
    ):
        by_id[r["id"]].intros_this_week = r["n"]
    wanted = {x for m in members for x in [*m.liked, *(o for _, o in m.passed)]}
    others = load_members(conn, sorted(wanted - {m.id for m in members}))

    travel = {
        (r["start"], r["end"]): r["minutes"]
        for r in rows(
            conn,
            """
            select t.from_area::text as start, t.to_area::text as end, t.minutes
            from public.area_travel_minutes t
            join public.areas a on a.id = t.from_area where a.city_code = %s
            """,
            (city,),
        )
    }
    excluded = {
        pair_key(r["a"], r["b"])
        for r in rows(
            conn,
            "select a_id::text as a, b_id::text as b from public.matching_excluded_pairs(%s, %s)",
            (city, week_start),
        )
    }
    return Pool(
        city_code=city,
        members=members,
        questions=load_questions(conn),
        travel=travel,
        excluded=excluded,
        others={m.id: m for m in others},
        same_gender=_same_gender(conn, city),
        require_review=city_row[0]["require_pair_review"],
    )


def load_event_pool(conn: Connection, event_id: str) -> tuple[Pool, list[tuple[str, str]], str]:
    """(members safe to show, ticks, event title)."""
    event = rows(
        conn,
        "select city_code, title from public.events "
        "where id = %s::uuid and picks_close_at <= now()",
        (event_id,),
    )
    if not event:
        raise ValueError("no event with closed picks")
    city = event[0]["city_code"]
    picks = [
        (r["picker"], r["picked"])
        for r in rows(
            conn,
            "select picker_id::text as picker, picked_id::text as picked "
            "from public.event_picks where event_id = %s::uuid",
            (event_id,),
        )
    ]
    ids = [
        r["id"]
        for r in rows(
            conn,
            "select id::text as id from public.profiles "
            "where id = any (%s::uuid[]) and public.member_is_safe(id) "
            # Nobody is introduced, after an event either, before they agree.
            "and public.has_core_consent(id) and public.age_is_matched(id) "
            # A test event is only ever met by test members, and a real one by real ones.
            "and is_test = (select e.is_test from public.events e where e.id = %s::uuid)",
            (sorted({x for pick in picks for x in pick}), event_id),
        )
    ]
    excluded = {
        pair_key(r["a"], r["b"])
        for r in rows(
            conn,
            "select a_id::text as a, b_id::text as b from public.matching_excluded_pairs(%s)",
            (city,),
        )
    }
    pool = Pool(
        city_code=city,
        members=load_members(conn, ids),
        questions={},
        excluded=excluded,
        same_gender=_same_gender(conn, city),
    )
    return pool, picks, event[0]["title"]
