from __future__ import annotations

from mila_engine.config import Params
from mila_engine.filters import Arrays
from mila_engine.model import Member, Pool, Preference
from mila_engine.pipeline import cap_for, narrow_musts


def member(member_id: str, gender: str, age: int = 28) -> Member:
    other = "man" if gender == "woman" else "woman"
    return Member(id=member_id, gender=gender, interested_in=frozenset({other}), age=age)


def test_musts_that_rule_out_almost_everyone_are_flagged() -> None:
    fussy, easy = member("m-fussy", "man"), member("m-easy", "man")
    fussy.preferences = {"age": Preference("age", "must", {"min": 40, "max": 41})}
    women = [member(f"w{i}", "woman") for i in range(25)]
    women[0].age = 40
    pool = Pool(city_code="t", members=[fussy, easy, *women], questions={})
    assert narrow_musts(pool, Arrays(pool)) == ["m-fussy"]

    small = Pool(city_code="t", members=[fussy, *women[1:10]], questions={})
    assert narrow_musts(small, Arrays(small)) == []  # too few to say anything


def test_weekly_limits() -> None:
    params = Params()
    assert cap_for(member("w", "woman"), params) == 2
    assert cap_for(member("m", "man"), params) == 1
    busy = member("w2", "woman")
    busy.has_upcoming_date = True
    assert cap_for(busy, params) == 1


def test_a_re_run_counts_what_the_week_already_holds() -> None:
    params = Params()
    woman, man = member("w", "woman"), member("m", "man")
    woman.intros_this_week, man.intros_this_week = 1, 1
    assert (cap_for(woman, params), cap_for(man, params)) == (1, 0)
    woman.has_upcoming_date = True
    assert cap_for(woman, params) == 0
