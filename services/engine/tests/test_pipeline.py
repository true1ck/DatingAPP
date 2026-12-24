"""propose() builds objects only for the pairs that can matter; results don't change."""

from __future__ import annotations

import random
from dataclasses import replace

import numpy as np
import numpy.typing as npt
import pytest
from synth import synthetic_city

from mila_engine import pipeline
from mila_engine.config import Params
from mila_engine.model import Pool


def every_candidate(
    candidates: npt.NDArray[np.bool_], mutual: object, final: object, bar: float
) -> npt.NDArray[np.bool_]:
    return np.triu(candidates, k=1)


def lived_in(size: int, seed: int = 5) -> Pool:
    """A synthetic city with a past: likes, passes, waits, reliability and blocks."""
    pool = synthetic_city(size, seed=seed)
    rng = random.Random(seed)
    ids = [m.id for m in pool.members]
    for member in pool.members:
        member.liked = rng.sample(ids, rng.randint(0, 4))
        member.passed = [("values", rng.choice(ids)) for _ in range(rng.randint(0, 3))]
        member.responses = rng.randint(0, 8)
        member.weeks_since_intro = rng.choice([0, 0, 1, 2, 3, 6])
        member.reliability = rng.choice([1.0, 1.0, 0.9, 0.7])
        member.intros_this_week = rng.choice([0] * 9 + [1])
    pool.excluded = {tuple(sorted(rng.sample(ids, 2))) for _ in range(size)}  # type: ignore[misc]
    return pool


def all_alike(size: int) -> Pool:
    """Every pair of a man and a woman scores the same, so only the tie-break orders them."""
    pool = synthetic_city(size)
    man, woman = pool.members[0], pool.members[-1]
    pool.members = [
        replace(man if i % 2 else woman, id=f"{i:032x}", preferences={}) for i in range(size)
    ]
    return pool


@pytest.mark.parametrize(
    ("pool", "bar"),
    [
        (lived_in(60), 0.6),
        (lived_in(300), 0.6),
        (lived_in(300), 0.72),
        (lived_in(300), 0.99),
        (all_alike(90), 0.3),
        (all_alike(90), 0.99),
    ],
    ids=["small", "city", "high-bar", "nobody-clears-it", "ties", "ties-below-the-bar"],
)
def test_leaving_pairs_out_changes_nothing(
    monkeypatch: pytest.MonkeyPatch, pool: Pool, bar: float
) -> None:
    params = replace(Params(), min_mutual_score=bar)
    built: list[int] = []
    real = pipeline.worth_keeping

    def counted(*args: object) -> npt.NDArray[np.bool_]:
        mask = real(*args)  # type: ignore[arg-type]
        built.append(int(mask.sum()))
        return mask

    monkeypatch.setattr(pipeline, "worth_keeping", counted)
    trimmed = pipeline.propose(pool, params, random.Random(3))
    monkeypatch.setattr(pipeline, "worth_keeping", every_candidate)
    full = pipeline.propose(pool, params, random.Random(3))

    assert trimmed == full
    assert full.considered >= built[0] > 0
    if bar > 0.9:
        # Nothing clears the bar: only the swap lists are left.
        assert not full.pairs
        assert built[0] <= len(pool.members) * pipeline.KEEP_PER_MEMBER < full.considered
