from __future__ import annotations

from typing import Any

import numpy as np
import pytest
from synth import QUESTIONS

from mila_engine.config import Weights
from mila_engine.filters import Arrays
from mila_engine.model import Answer, Member, Pool, Preference
from mila_engine.scoring import (
    directional_scores,
    final_scores,
    harmonic_mean,
    lifestyle_matrix,
    values_matrix,
    written_matrix,
)


def member(member_id: str, gender: str = "woman", **more: Any) -> Member:
    other = "man" if gender == "woman" else "woman"
    return Member(id=member_id, gender=gender, interested_in=frozenset({other}), age=28, **more)


def pool(*members: Member) -> Pool:
    return Pool(city_code="t", members=list(members), questions=QUESTIONS)


def pick(question: str, choice: str) -> dict[str, Answer]:
    return {question: Answer((choice,))}


@pytest.mark.parametrize(
    ("one", "two", "expected"),
    [
        ("within_1y", "within_1y", 1.0),
        ("within_1y", "1_2y", 0.5),
        ("within_1y", "3y_plus", 0.0),
        ("within_1y", "open", 0.5),
        ("open", "open", 1.0),
    ],
)
def test_ordered_answers(one: str, two: str, expected: float) -> None:
    p = pool(
        member("a", answers=pick("marriage_timeline", one)),
        member("b", "man", answers=pick("marriage_timeline", two)),
    )
    assert values_matrix(p)[0, 1] == expected


def test_unanswered_items_are_left_out_of_the_mean() -> None:
    p = pool(member("a", intent="serious"), member("b", "man", intent="serious"), member("c"))
    values = values_matrix(p)
    assert values[0, 1] == 1.0
    assert np.isnan(values[0, 2])


def test_lifestyle_averages_overlap_and_agreement() -> None:
    p = pool(
        member("a", drinking="never", answers={"weekend_style": Answer(("cafes", "reading"))}),
        member("b", "man", drinking="often", answers={"weekend_style": Answer(("cafes",))}),
    )
    assert lifestyle_matrix(p)[0, 1] == pytest.approx((0.5 + 0.0) / 2)


def test_written_answers_are_stretched_across_the_city() -> None:
    def written(*vector: float) -> dict[str, Answer]:
        return {"written_week": Answer(written="x", embedding=vector)}

    p = pool(
        member("a", answers=written(1, 0)),
        member("b", answers=written(1, 0.1)),
        member("c", answers=written(0, 1)),
        member("d"),
    )
    similarity = written_matrix(p)
    assert similarity[0, 1] == 1.0
    assert similarity[0, 2] == 0.0
    assert np.isnan(similarity[0, 3])


def scored(*members: Member) -> Any:
    p = pool(*members)
    return p, directional_scores(p, Arrays(p), Weights())


def test_missing_parts_do_not_count_against_a_pair() -> None:
    _, scores = scored(member("a", intent="serious"), member("b", "man", intent="serious"))
    assert scores.directional[0, 1] == 1.0


def test_nice_to_haves_are_one_sided() -> None:
    fussy = member(
        "a",
        intent="serious",
        preferences={"height": Preference("height", "nice", {"min": 190, "max": 200})},
    )
    _, scores = scored(fussy, member("b", "man", intent="serious", height_cm=170))
    assert scores.directional[0, 1] < scores.directional[1, 0] == 1.0


def test_taste_gains_weight_with_answers() -> None:
    liked = member("b", "man", intent="serious", diet="veg")
    for responses, weight in ((0, 0.0), (2, 0.04), (9, 0.1)):
        viewer = member("a", liked=["b"], responses=responses)
        _, scores = scored(viewer, liked)
        assert scores.taste_weight[0] == pytest.approx(weight)


def test_one_side_at_zero_means_no_mutual_score() -> None:
    assert harmonic_mean(np.array([0.0]), np.array([0.9]))[0] == 0
    assert harmonic_mean(np.array([0.5]), np.array([1.0]))[0] == pytest.approx(2 / 3)


def test_reliability_and_waiting() -> None:
    p, scores = scored(
        member("a", intent="serious", reliability=0.8),
        member("b", "man", intent="serious", weeks_since_intro=9),
    )
    mutual, final = final_scores(p, scores)
    assert mutual[0, 1] == 1.0
    assert final[0, 1] == pytest.approx(0.8 + 0.06)


def test_two_passes_for_one_reason_demote_look_alikes() -> None:
    alike: dict[str, Any] = {"intent": "serious", "diet": "veg", "drinking": "never"}
    p, scores = scored(
        member("a", passed=[("values", "b"), ("values", "c")]),
        member("b", "man", **alike),
        member("c", "man", **alike),
        member("d", "man", **alike),
        member("e", "man", intent="not_sure", diet="jain", drinking="often"),
    )
    mutual, final = final_scores(p, scores)
    assert final[0, 3] == pytest.approx(mutual[0, 3] - 0.05)
    assert final[0, 4] == pytest.approx(mutual[0, 4])
