"""Hard filters (plan section 11), vectorised.

meets() must agree with public.meets_preference in the database, which tells
members how many people a must rules out.
"""

from __future__ import annotations

import numpy as np
import numpy.typing as npt

from .model import Pool, Preference

BoolArray = npt.NDArray[np.bool_]
FloatArray = npt.NDArray[np.float64]


class Arrays:
    """Member attributes as columns."""

    def __init__(self, pool: Pool) -> None:
        members = pool.members
        self.size = len(members)
        self.index = {m.id: i for i, m in enumerate(members)}
        self.age = np.array([m.age for m in members], dtype=np.float64)
        self.height = np.array(
            [np.nan if m.height_cm is None else m.height_cm for m in members], dtype=np.float64
        )
        self.text = {
            name: np.array([getattr(m, name) or "" for m in members], dtype=np.str_)
            for name in ("intent", "diet", "smoking", "drinking", "wants_children", "gender")
        }
        self.religion = np.array([(m.religion or "").lower() for m in members], dtype=np.str_)
        self.has_children = np.array(
            [-1 if m.has_children is None else int(m.has_children) for m in members]
        )
        languages = sorted({language.lower() for m in members for language in m.languages})
        self.language_column = {language: i for i, language in enumerate(languages)}
        self.speaks = np.zeros((self.size, len(languages)), dtype=bool)
        for row, member in enumerate(members):
            for language in member.languages:
                self.speaks[row, self.language_column[language.lower()]] = True

        areas = sorted({m.area_id for m in members if m.area_id})
        column = {area: i for i, area in enumerate(areas)}
        # The last row and column stand for "no area": always unknown.
        minutes = np.full((len(areas) + 1, len(areas) + 1), np.inf)
        for (start, end), value in pool.travel.items():
            if start in column and end in column:
                minutes[column[start], column[end]] = value
        self.minutes = minutes
        self.area = np.array([column.get(m.area_id or "", len(areas)) for m in members])

    def meets(self, viewer: int, preference: Preference) -> BoolArray:
        """Who satisfies one of the viewer's preferences. Unknown never does."""
        value = preference.value
        name = preference.attribute
        result: BoolArray
        if name == "age":
            result = (self.age >= value["min"]) & (self.age <= value["max"])
        elif name == "height":
            result = (self.height >= value["min"]) & (self.height <= value["max"])
        elif name == "travel_minutes":
            result = self.minutes[self.area[viewer], self.area] <= value["max"]
        elif name in ("intent", "diet", "smoking", "drinking"):
            result = np.isin(self.text[name], [str(v) for v in value["any_of"]])
        elif name == "children":
            result = np.ones(self.size, dtype=bool)
            if "has_children" in value:
                result &= self.has_children == int(bool(value["has_children"]))
            if "any_of" in value:
                wanted = [str(v) for v in value["any_of"]]
                result &= np.isin(self.text["wants_children"], wanted)
        elif name == "religion":
            wanted = [str(v).lower() for v in value["any_of"] if v]
            result = np.isin(self.religion, wanted)
        elif name == "languages":
            columns = [
                self.language_column[str(v).lower()]
                for v in value["any_of"]
                if str(v).lower() in self.language_column
            ]
            result = self.speaks[:, columns].any(axis=1)
        else:
            result = np.zeros(self.size, dtype=bool)
        return result


def orientation_matrix(pool: Pool, arrays: Arrays) -> BoolArray:
    """[i, j]: each is a gender the other wants to meet."""
    wants = np.zeros((arrays.size, arrays.size), dtype=bool)
    for i, member in enumerate(pool.members):
        wants[i] = np.isin(arrays.text["gender"], list(member.interested_in))
    both: BoolArray = wants & wants.T
    if not pool.same_gender:
        both &= arrays.text["gender"][:, None] != arrays.text["gender"][None, :]
    np.fill_diagonal(both, False)
    return both


def musts_matrix(pool: Pool, arrays: Arrays) -> BoolArray:
    """[i, j]: j meets every must of i."""
    result = np.ones((arrays.size, arrays.size), dtype=bool)
    for i, member in enumerate(pool.members):
        for preference in member.preferences.values():
            if preference.importance == "must":
                result[i] &= arrays.meets(i, preference)
    return result


def nice_matrix(pool: Pool, arrays: Arrays) -> FloatArray:
    """[i, j]: share of i's nice-to-haves that j meets; 1 if i has none."""
    result = np.ones((arrays.size, arrays.size))
    for i, member in enumerate(pool.members):
        nice = [p for p in member.preferences.values() if p.importance == "nice"]
        if nice:
            result[i] = np.mean([arrays.meets(i, p) for p in nice], axis=0)
    return result


def candidate_matrix(pool: Pool, arrays: Arrays) -> BoolArray:
    musts = musts_matrix(pool, arrays)
    candidates: BoolArray = orientation_matrix(pool, arrays) & musts & musts.T
    for one, two in pool.excluded:
        i, j = arrays.index.get(one), arrays.index.get(two)
        if i is not None and j is not None:
            candidates[i, j] = candidates[j, i] = False
    return candidates
