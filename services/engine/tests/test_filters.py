from __future__ import annotations

from typing import Any

from mila_engine.filters import Arrays, candidate_matrix, orientation_matrix
from mila_engine.model import Member, Pool, Preference


def member(member_id: str, gender: str = "woman", wants: str = "man", **more: Any) -> Member:
    return Member(id=member_id, gender=gender, interested_in=frozenset({wants}), age=28, **more)


def pool(*members: Member, **more: Any) -> Pool:
    return Pool(city_code="t", members=list(members), questions={}, **more)


def meets(attribute: str, value: dict[str, Any], **other: Any) -> bool:
    p = pool(
        member("a", area_id="here"),
        member("b", "man", "woman", **other),
        travel={("here", "there"): 40},
    )
    return bool(Arrays(p).meets(0, Preference(attribute, "must", value))[1])


def test_each_rule() -> None:
    assert meets("age", {"min": 28, "max": 28})
    assert not meets("age", {"min": 29, "max": 35})
    assert meets("height", {"min": 160, "max": 180}, height_cm=170)
    assert meets("travel_minutes", {"max": 40}, area_id="there")
    assert not meets("travel_minutes", {"max": 39}, area_id="there")
    assert meets("intent", {"any_of": ["serious"]}, intent="serious")
    assert meets("children", {"has_children": False}, has_children=False)
    assert not meets("children", {"any_of": ["yes"]}, wants_children="open")
    assert meets("religion", {"any_of": ["hindu"]}, religion="Hindu")
    assert meets("languages", {"any_of": ["TAMIL", "Odia"]}, languages=frozenset({"Tamil"}))
    assert not meets("languages", {"any_of": ["Odia"]}, languages=frozenset({"Tamil"}))


def test_what_is_unknown_never_meets_a_must() -> None:
    assert not meets("height", {"min": 100, "max": 250})
    assert not meets("travel_minutes", {"max": 999})
    assert not meets("travel_minutes", {"max": 999}, area_id="unmapped")
    assert not meets("smoking", {"any_of": ["never"]})
    assert not meets("children", {"has_children": False})
    assert not meets("religion", {"any_of": ["Hindu"]})


def test_orientation_and_the_same_gender_flag() -> None:
    a, b = member("a", "woman", "woman"), member("b", "woman", "woman")
    c = member("c", "man", "woman")
    for flag in (False, True):
        p = pool(a, b, c, same_gender=flag)
        matrix = orientation_matrix(p, Arrays(p))
        assert bool(matrix[0, 1]) is flag
        assert not matrix[0, 2]  # c likes women, a does not like men
        assert not matrix.diagonal().any()


def test_excluded_pairs_and_one_sided_musts() -> None:
    a = member("a")
    b = member("b", "man", "woman")
    c = member("c", "man", "woman")
    c.preferences = {"age": Preference("age", "must", {"min": 40, "max": 50})}
    p = pool(a, b, c)
    assert candidate_matrix(p, Arrays(p))[0].tolist() == [False, True, False]
    p.excluded = {("a", "b")}
    assert not candidate_matrix(p, Arrays(p)).any()
