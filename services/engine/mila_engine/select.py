"""Picks the week's pairs: greedy with caps, then fairness and exploration."""

from __future__ import annotations

import random
from collections.abc import Sequence
from dataclasses import dataclass


# eq=False: pairs are compared by identity, which the lookups below rely on.
@dataclass(eq=False, slots=True)
class Pair:
    a: int
    b: int
    mutual: float
    final: float
    # Its taste part is below what a member usually gets.
    explore_eligible: bool = False
    is_explore: bool = False
    placed_for_fairness: bool = False

    def other(self, member: int) -> int:
        return self.b if member == self.a else self.a

    def has(self, member: int) -> bool:
        return member in (self.a, self.b)


class Week:
    """The pairs chosen so far and each member's free places."""

    def __init__(self, caps: Sequence[int]) -> None:
        self.slots = list(caps)
        self.chosen: list[Pair] = []

    def fits(self, pair: Pair) -> bool:
        return self.slots[pair.a] > 0 and self.slots[pair.b] > 0

    def add(self, pair: Pair) -> None:
        self.chosen.append(pair)
        self.slots[pair.a] -= 1
        self.slots[pair.b] -= 1

    def remove(self, pair: Pair) -> None:
        self.chosen.remove(pair)
        self.slots[pair.a] += 1
        self.slots[pair.b] += 1

    def has_intro(self, member: int) -> bool:
        return any(p.has(member) for p in self.chosen)


def fairness_pass(week: Week, pairs: Sequence[Pair], starved: Sequence[int]) -> None:
    """Each starved member gets their best pair above the bar.

    A free partner is used if there is one. Otherwise the partner's weakest
    pair makes room, unless that would leave another starved member with none.
    `pairs` is sorted best first; `starved` longest wait first.
    """
    waiting = set(starved)
    theirs: dict[int, list[Pair]] = {member: [] for member in starved}
    for pair in pairs:
        for member in (pair.a, pair.b):
            if member in theirs:
                theirs[member].append(pair)
    for member in starved:
        if week.has_intro(member):
            continue
        own = theirs[member]
        best = next((p for p in own if week.fits(p)), None)
        if best is None:
            for candidate in own:
                partner = candidate.other(member)
                removable = [
                    p
                    for p in week.chosen
                    if p.has(partner)
                    and not p.placed_for_fairness
                    and p.other(partner) not in waiting
                ]
                if not removable:
                    continue
                displaced = min(removable, key=lambda p: p.final)
                week.remove(displaced)
                if week.fits(candidate):
                    best = candidate
                    break
                week.add(displaced)
        if best is not None:
            best.placed_for_fairness = True
            week.add(best)


def explore_pass(week: Week, pairs: Sequence[Pair], share: float, rng: random.Random) -> None:
    """About `share` of the week is above the bar but outside the usual taste."""
    for pair in week.chosen:
        pair.is_explore = pair.explore_eligible
    wanted = round(share * len(week.chosen)) - sum(p.is_explore for p in week.chosen)
    if wanted <= 0:
        return
    taken = set(week.chosen)
    candidates = [p for p in pairs if p.explore_eligible and p not in taken]
    rng.shuffle(candidates)
    for candidate in candidates:
        if wanted <= 0:
            return
        # Swap one side's usual pair for this one, without leaving anyone empty.
        for member in (candidate.a, candidate.b):
            usual = [
                p
                for p in week.chosen
                if p.has(member) and not p.is_explore and not p.placed_for_fairness
            ]
            if not usual:
                continue
            old = min(usual, key=lambda p: p.final)
            left_behind = old.other(member)
            if not candidate.has(left_behind) and sum(p.has(left_behind) for p in week.chosen) < 2:
                continue
            week.remove(old)
            if week.fits(candidate):
                candidate.is_explore = True
                week.add(candidate)
                wanted -= 1
                break
            week.add(old)


def pick_pairs(
    pairs: Sequence[Pair],
    caps: Sequence[int],
    bar: float,
    explore_share: float,
    starved: Sequence[int],
    rng: random.Random,
) -> list[Pair]:
    eligible = sorted(
        (p for p in pairs if p.mutual >= bar and p.final >= bar),
        key=lambda p: (-p.final, p.a, p.b),
    )
    week = Week(caps)
    for pair in eligible:
        if week.fits(pair):
            week.add(pair)
    fairness_pass(week, eligible, starved)
    explore_pass(week, eligible, explore_share, rng)
    # Places freed by the two passes go to the best pairs still waiting.
    for pair in eligible:
        if week.fits(pair) and pair not in week.chosen:
            pair.is_explore = pair.explore_eligible
            week.add(pair)
    return week.chosen
