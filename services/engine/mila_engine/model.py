"""What the engine knows about a member and a city."""

from __future__ import annotations

from collections.abc import Mapping
from dataclasses import dataclass, field
from typing import Any


@dataclass(frozen=True)
class Option:
    id: str
    label: str
    ordinal: int | None = None
    # An answer that sits halfway with every other one ("I'm open").
    any: bool = False


@dataclass(frozen=True)
class Question:
    id: str
    kind: str
    options: tuple[Option, ...] = ()
    text: str = ""


@dataclass(frozen=True)
class Answer:
    choice_ids: tuple[str, ...] = ()
    scale_value: int | None = None
    written: str | None = None
    embedding: tuple[float, ...] | None = None


@dataclass(frozen=True)
class Preference:
    attribute: str
    importance: str  # must | nice | none
    value: Mapping[str, Any]


@dataclass
class Member:
    id: str
    gender: str
    interested_in: frozenset[str]
    age: int
    area_id: str | None = None
    intent: str | None = None
    height_cm: int | None = None
    languages: frozenset[str] = frozenset()
    religion: str | None = None
    diet: str | None = None
    smoking: str | None = None
    drinking: str | None = None
    has_children: bool | None = None
    wants_children: str | None = None
    reliability: float = 1.0
    weeks_since_intro: int = 0
    has_upcoming_date: bool = False
    # Already introduced this week by an earlier run.
    intros_this_week: int = 0
    answers: dict[str, Answer] = field(default_factory=dict)
    preferences: dict[str, Preference] = field(default_factory=dict)
    prompts: list[tuple[str, str]] = field(default_factory=list)
    # Members they said yes to or wanted to meet again.
    liked: list[str] = field(default_factory=list)
    # (pass reason, member passed on)
    passed: list[tuple[str, str]] = field(default_factory=list)
    responses: int = 0


@dataclass
class Pool:
    city_code: str
    members: list[Member]
    questions: dict[str, Question]
    # (area, area) -> minutes
    travel: dict[tuple[str, str], int] = field(default_factory=dict)
    # Sorted id pairs that must never be proposed.
    excluded: set[tuple[str, str]] = field(default_factory=set)
    # Members outside this week's pool, only needed to learn taste from.
    others: dict[str, Member] = field(default_factory=dict)
    same_gender: bool = False
    require_review: bool = True


def pair_key(one: str, two: str) -> tuple[str, str]:
    """Order used by the database: a_id < b_id."""
    return (one, two) if one < two else (two, one)
