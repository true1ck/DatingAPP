"""Environment settings and the matching parameters kept in app_config."""

from __future__ import annotations

import os
from collections.abc import Mapping
from dataclasses import asdict, dataclass, field
from typing import Any


@dataclass(frozen=True)
class Weights:
    values: float = 0.35
    nice_to_haves: float = 0.25
    lifestyle: float = 0.15
    written: float = 0.15
    taste: float = 0.10


@dataclass(frozen=True)
class Params:
    weights: Weights = field(default_factory=Weights)
    max_intros_by_gender: Mapping[str, int] = field(
        default_factory=lambda: {"woman": 2, "man": 1, "nonbinary": 1}
    )
    max_pairs_per_person: int = 2
    min_mutual_score: float = 0.6
    explore_share: float = 0.2
    note_max_chars: int = 220

    @classmethod
    def from_config(cls, config: Mapping[str, Any]) -> Params:
        """Builds from app_config rows; a missing key keeps the default."""
        base = cls()
        return cls(
            weights=Weights(**config["weights"]) if "weights" in config else base.weights,
            max_intros_by_gender=config.get("max_intros_by_gender", base.max_intros_by_gender),
            max_pairs_per_person=int(config.get("max_pairs_per_person", base.max_pairs_per_person)),
            min_mutual_score=float(config.get("min_mutual_score", base.min_mutual_score)),
            explore_share=float(config.get("explore_share", base.explore_share)),
            note_max_chars=int(config.get("intro_note_max_chars", base.note_max_chars)),
        )

    def to_json(self) -> dict[str, Any]:
        return asdict(self)


@dataclass(frozen=True)
class Settings:
    database_url: str
    engine_secret: str | None = None
    anthropic_api_key: str | None = None
    # Which model writes notes. Unset means every note is the template.
    note_model: str | None = None
    # Where errors are reported. Unset sends nothing.
    sentry_dsn: str | None = None

    @classmethod
    def from_env(cls, env: Mapping[str, str] | None = None) -> Settings:
        env = os.environ if env is None else env
        url = env.get("DATABASE_URL")
        if not url:
            raise RuntimeError("DATABASE_URL is not set")
        return cls(
            database_url=url,
            engine_secret=env.get("ENGINE_SECRET") or None,
            anthropic_api_key=env.get("ANTHROPIC_API_KEY") or None,
            note_model=env.get("NOTE_MODEL") or None,
            sentry_dsn=env.get("SENTRY_DSN") or None,
        )
