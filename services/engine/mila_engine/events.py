"""Event picks: people who ticked each other are introduced (plan section 11)."""

from __future__ import annotations

from collections.abc import Iterable

from .model import Pool, pair_key


def event_pairs(pool: Pool, picks: Iterable[tuple[str, str]]) -> list[tuple[str, str]]:
    """Mutual ticks that may become introductions.

    The score bar and musts don't apply: they met. Orientation, blocks, reports
    and "never twice" still do. `pool.members` holds only members safe to show.
    """
    ticked = set(picks)
    members = {m.id: m for m in pool.members}
    result = set()
    for picker, picked in ticked:
        one, two = members.get(picker), members.get(picked)
        if one is None or two is None or (picked, picker) not in ticked:
            continue
        if two.gender not in one.interested_in or one.gender not in two.interested_in:
            continue
        if one.gender == two.gender and not pool.same_gender:
            continue
        if pair_key(picker, picked) not in pool.excluded:
            result.add(pair_key(picker, picked))
    return sorted(result)


def event_note(title: str, max_chars: int) -> str:
    note = f"You both picked each other at {title}."
    return note if len(note) <= max_chars else "You both picked each other at the event."
