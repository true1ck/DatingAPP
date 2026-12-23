"""The plan's engine tests on a synthetic city of 2,000 members."""

from __future__ import annotations

import random
import time
from collections import Counter

from synth import naive_meets, synthetic_city

from mila_engine.config import Params
from mila_engine.filters import Arrays, musts_matrix
from mila_engine.model import Pool, pair_key
from mila_engine.pipeline import Proposal, cap_for, propose

PARAMS = Params()


def check_rules(pool: Pool, proposal: Proposal) -> None:
    members = {m.id: m for m in pool.members}
    seen: Counter[str] = Counter()
    keys = set()
    for pair in proposal.pairs:
        a, b = members[pair.a_id], members[pair.b_id]
        for one, two in ((a, b), (b, a)):
            seen[one.id] += 1
            assert two.gender in one.interested_in
            for preference in one.preferences.values():
                if preference.importance == "must":
                    assert naive_meets(pool, one, preference, two), preference
        assert pair.mutual >= PARAMS.min_mutual_score
        assert pair.final >= PARAMS.min_mutual_score
        key = pair_key(a.id, b.id)
        assert key == (pair.a_id, pair.b_id)
        assert key not in pool.excluded and key not in keys
        keys.add(key)
    for member_id, count in seen.items():
        assert count <= cap_for(members[member_id], PARAMS)


def test_filters_agree_with_the_plain_rules() -> None:
    pool = synthetic_city(150)
    matrix = musts_matrix(pool, Arrays(pool))
    for i, viewer in enumerate(pool.members):
        musts = [p for p in viewer.preferences.values() if p.importance == "must"]
        for j, other in enumerate(pool.members):
            assert matrix[i, j] == all(naive_meets(pool, viewer, p, other) for p in musts)


def test_three_weeks_of_a_city_of_2000() -> None:
    pool = synthetic_city(2000)
    men_with_someone: set[str] = set()
    men_served: set[str] = set()
    for week in range(3):
        started = time.perf_counter()
        proposal = propose(pool, PARAMS, random.Random(week))
        assert time.perf_counter() - started < 60

        check_rules(pool, proposal)
        members = {m.id: m for m in pool.members}
        for pair in proposal.scored:
            if pair.mutual >= PARAMS.min_mutual_score and pair.final >= PARAMS.min_mutual_score:
                men_with_someone |= {
                    x for x in (pair.a_id, pair.b_id) if members[x].gender == "man"
                }
        introduced = {x for p in proposal.pairs for x in (p.a_id, p.b_id)}
        men_served |= {x for x in introduced if members[x].gender == "man"}

        # Next week: nobody meets the same person again, and waits are updated.
        pool.excluded |= {(p.a_id, p.b_id) for p in proposal.pairs}
        for member in pool.members:
            member.weeks_since_intro = (
                0 if member.id in introduced else member.weeks_since_intro + 1
            )
        assert len(proposal.pairs) > 500

    assert men_with_someone - men_served == set()
