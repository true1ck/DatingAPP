from __future__ import annotations

import random

from mila_engine.select import Pair, pick_pairs


def pair(a: int, b: int, score: float, **more: bool) -> Pair:
    return Pair(a=a, b=b, mutual=score, final=score, **more)


def chosen(
    pairs: list[Pair], caps: list[int], starved: list[int] | None = None, share: float = 0.0
) -> set[tuple[int, int]]:
    result = pick_pairs(pairs, caps, 0.6, share, starved or [], random.Random(1))
    return {(p.a, p.b) for p in result}


def test_best_first_within_each_cap() -> None:
    # 0 takes two, 1-3 take one.
    pairs = [pair(0, 1, 0.9), pair(0, 2, 0.8), pair(0, 3, 0.7)]
    assert chosen(pairs, [2, 1, 1, 1]) == {(0, 1), (0, 2)}


def test_nothing_below_the_bar() -> None:
    assert chosen([pair(0, 1, 0.59)], [1, 1]) == set()
    assert chosen([Pair(0, 1, mutual=0.55, final=0.62)], [1, 1]) == set()
    assert chosen([Pair(0, 1, mutual=0.62, final=0.55)], [1, 1]) == set()


def test_a_starved_member_displaces_the_weakest_pair() -> None:
    # 0 has two places; 3 has waited and only knows 0.
    pairs = [pair(0, 1, 0.9), pair(0, 2, 0.8), pair(0, 3, 0.7)]
    assert chosen(pairs, [2, 1, 1, 1], starved=[3]) == {(0, 1), (0, 3)}


def test_a_free_partner_is_used_before_displacing_anyone() -> None:
    pairs = [pair(0, 1, 0.9), pair(0, 2, 0.8), pair(3, 2, 0.65)]
    assert chosen(pairs, [1, 1, 1, 1], starved=[2]) == {(0, 1), (3, 2)}


def test_one_starved_member_never_displaces_another() -> None:
    pairs = [pair(0, 1, 0.9), pair(0, 2, 0.8)]
    assert chosen(pairs, [1, 1, 1], starved=[1, 2]) == {(0, 1)}


def test_the_displaced_partner_is_filled_again_if_possible() -> None:
    pairs = [pair(0, 1, 0.9), pair(0, 2, 0.8), pair(3, 1, 0.65)]
    assert chosen(pairs, [1, 1, 1, 1], starved=[2]) == {(0, 2), (3, 1)}


def test_explore_swaps_in_an_unusual_pair_without_emptying_anyone() -> None:
    pairs = [
        pair(0, 1, 0.9),
        pair(0, 2, 0.85),
        pair(3, 1, 0.8),
        pair(3, 2, 0.75),
        pair(0, 4, 0.7, explore_eligible=True),
    ]
    result = pick_pairs(pairs, [2, 2, 2, 2, 1], 0.6, 0.25, [], random.Random(1))
    assert [(p.a, p.b) for p in result if p.is_explore] == [(0, 4)]
    members = {m for p in result for m in (p.a, p.b)}
    assert members == {0, 1, 2, 3, 4}
    assert all(sum(p.has(m) for p in result) <= cap for m, cap in enumerate([2, 2, 2, 2, 1]))
