"""Directional scores, then one mutual score per pair (plan section 11).

A part that can't be computed for a pair (no answers, no embeddings) is left
out and the other weights are scaled up, rather than counted as zero.
"""

from __future__ import annotations

from collections.abc import Iterable, Iterator
from dataclasses import dataclass

import numpy as np
import numpy.typing as npt

from .config import Weights
from .features import feature_matrix, unit_rows
from .filters import Arrays, nice_matrix
from .model import Member, Pool

FloatArray = npt.NDArray[np.float64]

PART_NAMES = ("values", "nice_to_haves", "lifestyle", "written", "taste")

INTENT_SCALE = {"serious": 1, "marriage_open": 2, "marriage_1_2y": 3}
DRINKING_SCALE = {"never": 1, "sometimes": 2, "often": 3}
VALUE_QUESTIONS = (
    "marriage_timeline",
    "family_involvement",
    "religion_importance",
    "live_in_5y",
)
TASTE_FULL_AFTER = 5
WAIT_BOOST_PER_WEEK = 0.02
WAIT_BOOST_WEEKS = 3
VARIETY_SIMILARITY = 0.8
VARIETY_PENALTY = 0.05
# Reasons that say something about the person passed on.
VARIETY_REASONS = ("values", "distance", "attraction")


def _agreement(codes: list[str | None], ordinal: dict[str, int], anywhere: set[str]) -> FloatArray:
    """[i, j]: 1 if equal, 0.5 if adjacent or open, else 0; nan if unanswered."""
    known = sorted({c for c in codes if c is not None})
    table = np.full((len(known) + 1, len(known) + 1), np.nan)
    for a, one in enumerate(known):
        for b, two in enumerate(known):
            adjacent = one in ordinal and two in ordinal and abs(ordinal[one] - ordinal[two]) == 1
            halfway = adjacent or one in anywhere or two in anywhere
            table[a, b] = 1.0 if one == two else 0.5 if halfway else 0.0
    index = np.array([len(known) if c is None else known.index(c) for c in codes], dtype=int)
    result: FloatArray = table[np.ix_(index, index)]
    return result


def _question_agreement(pool: Pool, question_id: str) -> FloatArray:
    question = pool.questions.get(question_id)
    options = question.options if question else ()
    codes: list[str | None] = []
    for member in pool.members:
        answer = member.answers.get(question_id)
        codes.append(answer.choice_ids[0] if answer and answer.choice_ids else None)
    return _agreement(
        codes,
        {o.id: o.ordinal for o in options if o.ordinal is not None},
        {o.id for o in options if o.any},
    )


def _mean_known(parts: Iterable[FloatArray], size: int) -> FloatArray:
    """[i, j]: the mean of the parts that are known for the pair; nan if none is.

    Takes one part at a time: each is a whole city by city matrix.
    """
    total = np.zeros((size, size))
    count = np.zeros((size, size), dtype=np.uint8)
    for part in parts:
        known = ~np.isnan(part)
        np.add(total, part, out=total, where=known)
        count += known
    result: FloatArray = np.divide(total, count, out=np.full(total.shape, np.nan), where=count > 0)
    return result


def values_matrix(pool: Pool) -> FloatArray:
    members = pool.members

    def parts() -> Iterator[FloatArray]:
        yield _agreement([m.intent for m in members], INTENT_SCALE, {"not_sure"})
        yield _agreement([m.wants_children for m in members], {}, {"open"})
        for question in VALUE_QUESTIONS:
            yield _question_agreement(pool, question)

    return _mean_known(parts(), len(members))


def _jaccard(pool: Pool, question_id: str) -> FloatArray:
    chosen = []
    for member in pool.members:
        answer = member.answers.get(question_id)
        chosen.append(set(answer.choice_ids) if answer else set())
    options = sorted(set().union(*chosen)) if chosen else []
    matrix = np.array([[float(o in c) for o in options] for c in chosen]).reshape(
        len(chosen), len(options)
    )
    both = matrix @ matrix.T
    size = matrix.sum(axis=1)
    either = size[:, None] + size[None, :] - both
    result: FloatArray = np.divide(both, either, out=np.full(both.shape, np.nan), where=either > 0)
    return result


def lifestyle_matrix(pool: Pool) -> FloatArray:
    members = pool.members

    def parts() -> Iterator[FloatArray]:
        yield _jaccard(pool, "weekend_style")
        yield _agreement([m.drinking for m in members], DRINKING_SCALE, set())
        yield _agreement([m.diet for m in members], {}, set())
        yield _question_agreement(pool, "fitness")
        yield _question_agreement(pool, "work_hours")

    return _mean_known(parts(), len(members))


def _mean_embedding(member: Member) -> list[float] | None:
    vectors = [a.embedding for a in member.answers.values() if a.embedding]
    if not vectors:
        return None
    mean: list[float] = np.mean(np.array(vectors), axis=0).tolist()
    return mean


def written_matrix(pool: Pool) -> FloatArray:
    """Cosine similarity, stretched from the city's 5th to 95th percentile."""
    means = [_mean_embedding(m) for m in pool.members]
    size = len(means)
    result = np.full((size, size), np.nan)
    have = np.array([i for i, m in enumerate(means) if m is not None], dtype=int)
    if len(have) < 2:
        return result
    unit = unit_rows(np.array([m for m in means if m is not None]))
    cosine = unit @ unit.T
    # A mask, not triu_indices: a byte per pair rather than two integers.
    upper = np.triu(np.ones(cosine.shape, dtype=bool), k=1)
    low, high = np.percentile(cosine[upper], [5, 95])
    scaled = np.clip((cosine - low) / (high - low), 0, 1) if high > low else np.ones_like(cosine)
    result[np.ix_(have, have)] = scaled
    return result


def taste_matrix(pool: Pool, features: FloatArray, others: FloatArray) -> FloatArray:
    """[i, j]: how much j resembles the people i liked."""
    rows = {m.id: features[i] for i, m in enumerate(pool.members)}
    rows.update({key: others[i] for i, key in enumerate(pool.others)})
    result = np.full((len(pool.members), len(pool.members)), np.nan)
    for i, member in enumerate(pool.members):
        liked = [rows[x] for x in member.liked if x in rows]
        if liked:
            centre = unit_rows(np.mean(liked, axis=0, keepdims=True))[0]
            result[i] = np.clip(features @ centre, 0, 1)
    return result


@dataclass
class Scores:
    # [i, j] is how well j fits what i wants.
    directional: FloatArray
    parts: dict[str, FloatArray]
    features: FloatArray
    other_features: FloatArray
    taste_weight: FloatArray


def directional_scores(pool: Pool, arrays: Arrays, weights: Weights) -> Scores:
    features = feature_matrix(pool.members, pool.questions)
    others = feature_matrix(list(pool.others.values()), pool.questions)
    parts = {
        "values": values_matrix(pool),
        "nice_to_haves": nice_matrix(pool, arrays),
        "lifestyle": lifestyle_matrix(pool),
        "written": written_matrix(pool),
        "taste": taste_matrix(pool, features, others),
    }
    # Taste starts at nothing and reaches full weight after a few answers.
    learned = np.array(
        [min(m.responses, TASTE_FULL_AFTER) / TASTE_FULL_AFTER for m in pool.members]
    )
    taste_weight = weights.taste * learned

    total = np.zeros((arrays.size, arrays.size))
    used = np.zeros((arrays.size, arrays.size))
    for name in PART_NAMES:
        part = parts[name]
        weight: FloatArray | float = (
            taste_weight[:, None] if name == "taste" else getattr(weights, name)
        )
        known = ~np.isnan(part)
        total += np.where(known, np.nan_to_num(part) * weight, 0.0)
        used += np.where(known, weight, 0.0)
    directional: FloatArray = np.divide(total, used, out=np.zeros_like(total), where=used > 0)
    return Scores(directional, parts, features, others, taste_weight)


def harmonic_mean(one: FloatArray, two: FloatArray) -> FloatArray:
    both = (one > 0) & (two > 0)
    result: FloatArray = np.divide(2 * one * two, one + two, out=np.zeros_like(one), where=both)
    return result


def final_scores(pool: Pool, scores: Scores) -> tuple[FloatArray, FloatArray]:
    """(mutual, final): final allows for reliability, waiting and repeated passes."""
    mutual = harmonic_mean(scores.directional, scores.directional.T)
    reliability = np.array([m.reliability for m in pool.members])
    weeks = np.array([m.weeks_since_intro for m in pool.members])
    longest = np.minimum(np.maximum(weeks[:, None], weeks[None, :]), WAIT_BOOST_WEEKS)
    final = mutual * np.minimum(reliability[:, None], reliability[None, :])
    final = final + WAIT_BOOST_PER_WEEK * longest
    penalty = variety_penalty(pool, scores)
    final = final - penalty - penalty.T
    return mutual, final


def variety_penalty(pool: Pool, scores: Scores) -> FloatArray:
    """[i, j]: i passed twice for one reason on people who resemble j."""
    rows = {m.id: scores.features[i] for i, m in enumerate(pool.members)}
    rows.update({key: scores.other_features[i] for i, key in enumerate(pool.others)})
    result = np.zeros((len(pool.members), len(pool.members)))
    for i, member in enumerate(pool.members):
        for reason in VARIETY_REASONS:
            passed = [rows[x] for r, x in member.passed if r == reason and x in rows]
            if len(passed) >= 2:
                similar = (scores.features @ np.array(passed).T > VARIETY_SIMILARITY).any(axis=1)
                result[i, similar] = VARIETY_PENALTY
    return result
