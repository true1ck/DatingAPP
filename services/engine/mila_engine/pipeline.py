"""From a loaded pool to the pairs to propose. No database or network here."""

from __future__ import annotations

import random
from dataclasses import dataclass, field

import numpy as np

from .config import Params
from .filters import Arrays, BoolArray, candidate_matrix, musts_matrix, orientation_matrix
from .model import Member, Pool, pair_key
from .scoring import PART_NAMES, FloatArray, Scores, directional_scores, final_scores
from .select import Pair, pick_pairs

# Pairs kept per member for the review tool's swap list.
KEEP_PER_MEMBER = 20
# Whole weeks between a member's last drop and this run. Two means they got
# nothing in the last two drops, so this one must not be a third.
STARVED_AFTER_WEEKS = 2
NARROW_MUSTS_SHARE = 0.95
NARROW_MUSTS_MIN_POOL = 20


@dataclass
class ScoredPair:
    a_id: str
    b_id: str
    score_ab: float
    score_ba: float
    mutual: float
    final: float
    parts: dict[str, dict[str, float]]
    is_explore: bool = False


@dataclass
class Proposal:
    pairs: list[ScoredPair] = field(default_factory=list)
    # Chosen pairs plus each member's best alternatives.
    scored: list[ScoredPair] = field(default_factory=list)
    considered: int = 0
    # Men whose musts rule out almost everyone.
    narrow_musts: list[str] = field(default_factory=list)


def cap_for(member: Member, params: Params) -> int:
    """How many more introductions this member can take this week."""
    limit = min(params.max_intros_by_gender.get(member.gender, 1), params.max_pairs_per_person)
    if member.has_upcoming_date:
        limit = 1
    return max(limit - member.intros_this_week, 0)


def narrow_musts(pool: Pool, arrays: Arrays) -> list[str]:
    compatible = orientation_matrix(pool, arrays)
    musts = musts_matrix(pool, arrays)
    result = []
    for i, member in enumerate(pool.members):
        size = int(compatible[i].sum())
        if member.gender != "man" or size < NARROW_MUSTS_MIN_POOL:
            continue
        if (compatible[i] & ~musts[i]).sum() / size > NARROW_MUSTS_SHARE:
            result.append(member.id)
    return result


def _scored(pool: Pool, scores: Scores, i: int, j: int, pair: Pair) -> ScoredPair:
    if pool.members[i].id > pool.members[j].id:
        i, j = j, i
    parts = {
        direction: {
            name: round(float(scores.parts[name][x, y]), 4)
            for name in PART_NAMES
            if not np.isnan(scores.parts[name][x, y])
            and (name != "taste" or scores.taste_weight[x] > 0)
        }
        for direction, x, y in (("ab", i, j), ("ba", j, i))
    }
    a_id, b_id = pair_key(pool.members[i].id, pool.members[j].id)
    return ScoredPair(
        a_id=a_id,
        b_id=b_id,
        score_ab=round(float(scores.directional[i, j]), 4),
        score_ba=round(float(scores.directional[j, i]), 4),
        mutual=round(pair.mutual, 4),
        final=round(min(max(pair.final, 0.0), 9.0), 4),
        parts=parts,
        is_explore=pair.is_explore,
    )


def _explore_eligible(scores: Scores, candidates: np.ndarray, i: int, j: int) -> bool:
    """True when the pair sits below a member's usual taste score."""
    for x, y in ((i, j), (j, i)):
        if scores.taste_weight[x] <= 0 or np.isnan(scores.parts["taste"][x, y]):
            continue
        if scores.parts["taste"][x, y] < np.median(scores.parts["taste"][x][candidates[x]]):
            return True
    return False


def worth_keeping(
    candidates: BoolArray, mutual: FloatArray, final: FloatArray, bar: float
) -> BoolArray:
    """[i, j], i < j: the candidate pairs that need an object of their own.

    A pair can be chosen only if it is above the bar, and shown only if it is
    chosen or among either member's KEEP_PER_MEMBER best. All other candidates
    are counted and nothing more.
    """
    best = np.zeros_like(candidates)
    for i in range(len(candidates)):
        theirs = np.flatnonzero(candidates[i])
        if len(theirs) > KEEP_PER_MEMBER:
            # Stable, so equal scores go to the lower partner, as propose() orders them.
            theirs = theirs[np.argsort(-final[i, theirs], kind="stable")[:KEEP_PER_MEMBER]]
        best[i, theirs] = True
    above = candidates & (mutual >= bar) & (final >= bar)
    result: BoolArray = np.triu(above | best | best.T, k=1)
    return result


def propose(pool: Pool, params: Params, rng: random.Random) -> Proposal:
    if len(pool.members) < 2:
        return Proposal()
    # A fixed order makes a run repeatable.
    pool.members.sort(key=lambda m: m.id)
    arrays = Arrays(pool)
    candidates = candidate_matrix(pool, arrays)
    scores = directional_scores(pool, arrays, params.weights)
    mutual, final = final_scores(pool, scores)

    considered = int(np.count_nonzero(np.triu(candidates, k=1)))
    rows, columns = np.nonzero(worth_keeping(candidates, mutual, final, params.min_mutual_score))
    pairs = [
        Pair(
            a=int(i),
            b=int(j),
            mutual=float(mutual[i, j]),
            final=float(final[i, j]),
            explore_eligible=_explore_eligible(scores, candidates, int(i), int(j)),
        )
        for i, j in zip(rows, columns, strict=True)
    ]
    starved = sorted(
        (
            i
            for i, m in enumerate(pool.members)
            if m.gender == "man"
            and m.weeks_since_intro >= STARVED_AFTER_WEEKS
            and not m.intros_this_week
        ),
        key=lambda i: (-pool.members[i].weeks_since_intro, i),
    )
    chosen = pick_pairs(
        pairs,
        [cap_for(m, params) for m in pool.members],
        params.min_mutual_score,
        params.explore_share,
        starved,
        rng,
    )

    by_member: dict[int, list[Pair]] = {}
    for pair in sorted(pairs, key=lambda p: -p.final):
        for member in (pair.a, pair.b):
            if len(by_member.setdefault(member, [])) < KEEP_PER_MEMBER:
                by_member[member].append(pair)
    keep = {(p.a, p.b): p for found in by_member.values() for p in found}
    keep.update({(p.a, p.b): p for p in chosen})

    return Proposal(
        pairs=[_scored(pool, scores, p.a, p.b, p) for p in sorted(chosen, key=lambda p: -p.final)],
        scored=[_scored(pool, scores, p.a, p.b, p) for p in keep.values()],
        considered=considered,
        narrow_musts=narrow_musts(pool, arrays),
    )
