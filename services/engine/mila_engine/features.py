"""Turns answers and profile fields into vectors, for learned taste and variety.

Religion and languages are left out on purpose: they are matched only when a
member says so in their preferences, never inferred from who they liked.
"""

from __future__ import annotations

from collections.abc import Sequence

import numpy as np
import numpy.typing as npt

from .model import Member, Question

FloatArray = npt.NDArray[np.float64]

PROFILE_CHOICES: dict[str, tuple[str, ...]] = {
    "intent": ("serious", "marriage_1_2y", "marriage_open", "not_sure"),
    "diet": ("veg", "eggetarian", "non_veg", "vegan", "jain"),
    "smoking": ("never", "sometimes", "often"),
    "drinking": ("never", "sometimes", "often"),
    "wants_children": ("yes", "no", "open"),
}


def feature_matrix(members: Sequence[Member], questions: dict[str, Question]) -> FloatArray:
    """One unit-length row per member. Each question carries the same weight."""
    columns: list[FloatArray] = []
    for name, choices in PROFILE_CHOICES.items():
        block = np.zeros((len(members), len(choices)))
        for row, member in enumerate(members):
            value = getattr(member, name)
            if value in choices:
                block[row, choices.index(value)] = 1.0
        columns.append(block)

    for question in sorted(questions.values(), key=lambda q: q.id):
        if question.kind == "written":
            continue
        ids = [o.id for o in question.options]
        block = np.zeros((len(members), 1 if question.kind == "scale" else len(ids)))
        for row, member in enumerate(members):
            answer = member.answers.get(question.id)
            if answer is None:
                continue
            if question.kind == "scale":
                block[row, 0] = (answer.scale_value or 0) / 5
                continue
            chosen = [ids.index(c) for c in answer.choice_ids if c in ids]
            for column in chosen:
                block[row, column] = 1.0 / np.sqrt(len(chosen))
        columns.append(block)

    ages = np.array([[(m.age - 18) / 40] for m in members]).reshape(len(members), 1)
    matrix = np.hstack([*columns, ages])
    return unit_rows(matrix)


def unit_rows(matrix: FloatArray) -> FloatArray:
    norms = np.linalg.norm(matrix, axis=1, keepdims=True)
    result: FloatArray = np.divide(matrix, norms, out=np.zeros_like(matrix), where=norms > 0)
    return result
