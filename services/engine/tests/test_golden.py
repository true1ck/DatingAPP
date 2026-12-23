"""A 20-member city built by hand, with the pairs it must produce.

Woman w<i> is 22+i and man m<i> is 40+i. Unless said otherwise each accepts
only their counterpart's age, and everyone answers alike.
"""

from __future__ import annotations

import random
from dataclasses import replace

from synth import QUESTIONS

from mila_engine.config import Params
from mila_engine.model import Answer, Member, Pool, Preference
from mila_engine.pipeline import propose

ALIKE = {
    "marriage_timeline": Answer(("1_2y",)),
    "family_involvement": Answer(("consulted",)),
    "religion_importance": Answer(("somewhat",)),
    "live_in_5y": Answer(("this_city",)),
    "weekend_style": Answer(("cafes", "reading")),
    "fitness": Answer(("sometimes",)),
    "work_hours": Answer(("regular",)),
}
OPPOSITE = {
    "marriage_timeline": Answer(("within_1y",)),
    "family_involvement": Answer(("closely",)),
    "religion_importance": Answer(("very",)),
    "live_in_5y": Answer(("abroad",)),
    "weekend_style": Answer(("treks",)),
    "fitness": Answer(("often",)),
    "work_hours": Answer(("long",)),
}


def ages(low: int, high: int) -> dict[str, Preference]:
    return {"age": Preference("age", "must", {"min": low, "max": high})}


def person(member_id: str, gender: str, age: int, accepts: tuple[int, int]) -> Member:
    return Member(
        id=member_id,
        gender=gender,
        interested_in=frozenset({"woman" if gender == "man" else "man"}),
        age=age,
        intent="serious",
        diet="veg",
        drinking="never",
        wants_children="yes",
        answers=dict(ALIKE),
        preferences=ages(*accepts),
    )


def city() -> Pool:
    women = {i: person(f"w{i}", "woman", 22 + i, (40 + i, 40 + i)) for i in range(10)}
    men = {i: person(f"m{i}", "man", 40 + i, (22 + i, 22 + i)) for i in range(10)}

    # w0 could meet three men; women get two a week, so the weakest waits.
    women[0].preferences = ages(40, 42)
    women[1].preferences = ages(99, 99)
    women[2].preferences = ages(99, 99)
    men[1] = replace(men[1], preferences=ages(22, 22), drinking="often")
    men[2] = replace(men[2], preferences=ages(22, 22), drinking="often", diet="non_veg")
    # m7 wants nobody here, so w7's interest is not enough.
    men[7].preferences = ages(99, 99)
    # w9 and m9 want very different lives: below the bar.
    men[9].answers = dict(OPPOSITE)
    men[9].intent = "marriage_1_2y"
    men[9].wants_children = "no"
    men[9].diet = "non_veg"
    men[9].drinking = "often"

    return Pool(
        city_code="golden",
        members=[*women.values(), *men.values()],
        questions=QUESTIONS,
        excluded={("m8", "w8")},  # w8 blocked m8
    )


def test_golden_city() -> None:
    proposal = propose(city(), Params(), random.Random(0))
    assert sorted((p.a_id, p.b_id) for p in proposal.pairs) == [
        ("m0", "w0"),
        ("m1", "w0"),
        ("m3", "w3"),
        ("m4", "w4"),
        ("m5", "w5"),
        ("m6", "w6"),
    ]
    scores = {(p.a_id, p.b_id): p.mutual for p in proposal.scored}
    assert scores[("m0", "w0")] > scores[("m1", "w0")] > scores[("m2", "w0")] >= 0.6
    assert scores[("m9", "w9")] < 0.6
