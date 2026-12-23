"""Synthetic cities for tests. Question ids and options mirror supabase/seed."""

from __future__ import annotations

import math
import random

from mila_engine.model import Answer, Member, Option, Pool, Preference, Question


def _scale(*ids: str) -> tuple[Option, ...]:
    return tuple(Option(x, x, ordinal=i + 1) for i, x in enumerate(ids))


def _plain(*ids: str) -> tuple[Option, ...]:
    return tuple(Option(x, x) for x in ids)


QUESTIONS = {
    q.id: q
    for q in (
        Question(
            "marriage_timeline",
            "single",
            (*_scale("within_1y", "1_2y", "3y_plus"), Option("open", "open", any=True)),
        ),
        Question("family_involvement", "single", _scale("little", "consulted", "closely")),
        Question("religion_importance", "single", _scale("not_at_all", "somewhat", "very")),
        Question(
            "live_in_5y",
            "single",
            (*_plain("this_city", "other_india", "abroad"), Option("flexible", "f", any=True)),
        ),
        Question(
            "weekend_style",
            "multi",
            _plain("run_sport", "cafes", "live_music", "treks", "cooking", "reading", "slow"),
        ),
        Question("fitness", "single", _scale("rarely", "sometimes", "often")),
        Question(
            "work_hours",
            "single",
            (*_scale("regular", "long"), Option("flexible", "flexible", any=True)),
        ),
        Question("written_week", "written"),
    )
}


def _answers(rng: random.Random) -> dict[str, Answer]:
    answers = {}
    for question in QUESTIONS.values():
        ids = [o.id for o in question.options]
        if question.kind == "single":
            answers[question.id] = Answer((rng.choice(ids),))
        elif question.kind == "multi":
            answers[question.id] = Answer(tuple(rng.sample(ids, rng.randint(1, 3))))
        else:
            vector = tuple(rng.gauss(0.3, 1) for _ in range(16))
            answers[question.id] = Answer(written="words", embedding=vector)
    return answers


def _preferences(rng: random.Random, gender: str, age: int) -> dict[str, Preference]:
    low, high = (age - 1, age + 7) if gender == "woman" else (age - 7, age + 2)
    found = {"age": Preference("age", "must", {"min": low, "max": high})}

    def maybe(share: float, name: str, importance: str, value: dict[str, object]) -> None:
        if rng.random() < share:
            found[name] = Preference(name, importance, value)

    maybe(0.5, "travel_minutes", "must", {"max": rng.choice([45, 60, 75])})
    maybe(0.3, "smoking", "must", {"any_of": ["never"]})
    maybe(0.1, "diet", "must", {"any_of": ["veg", "jain", "vegan"]})
    maybe(0.15, "intent", "must", {"any_of": ["serious", "marriage_open", "marriage_1_2y"]})
    maybe(0.08, "children", "must", {"has_children": False})
    maybe(0.05, "religion", "must", {"any_of": ["Hindu"]})
    maybe(0.3, "drinking", "nice", {"any_of": ["never", "sometimes"]})
    maybe(0.3, "height", "nice", {"min": 155, "max": 185})
    maybe(0.3, "languages", "nice", {"any_of": ["Kannada", "Hindi"]})
    return found


def synthetic_city(size: int = 2000, men_share: float = 0.58, seed: int = 7) -> Pool:
    rng = random.Random(seed)
    areas = {f"area{i}": (rng.uniform(0, 14), rng.uniform(0, 14)) for i in range(18)}
    travel = {
        (a, b): 10 if a == b else round(12 + math.dist(p, q) * 3.4)
        for a, p in areas.items()
        for b, q in areas.items()
    }
    members = []
    men = round(size * men_share)
    for i in range(size):
        gender = "man" if i < men else "woman"
        age = min(45, max(21, round(rng.gauss(30 if gender == "man" else 28, 3.5))))
        members.append(
            Member(
                id=f"{rng.getrandbits(128):032x}",
                gender=gender,
                interested_in=frozenset({"woman" if gender == "man" else "man"}),
                age=age,
                area_id=rng.choice(list(areas)),
                intent=rng.choices(
                    ["serious", "marriage_1_2y", "marriage_open", "not_sure"], [4, 2, 3, 1]
                )[0],
                height_cm=round(rng.gauss(172 if gender == "man" else 160, 7)),
                languages=frozenset(rng.sample(["English", "Hindi", "Kannada", "Tamil"], 2)),
                religion=rng.choices(["Hindu", "Muslim", "Christian", None], [6, 1, 1, 2])[0],
                diet=rng.choices(
                    ["veg", "eggetarian", "non_veg", "vegan", "jain"], [3, 1, 5, 1, 1]
                )[0],
                smoking=rng.choices(["never", "sometimes", "often"], [7, 2, 1])[0],
                drinking=rng.choices(["never", "sometimes", "often"], [4, 5, 1])[0],
                has_children=rng.random() < 0.03,
                wants_children=rng.choice(["yes", "no", "open"]),
                answers=_answers(rng),
                preferences=_preferences(rng, gender, age),
            )
        )
    return Pool(city_code="test", members=members, questions=QUESTIONS, travel=travel)


def naive_meets(pool: Pool, viewer: Member, preference: Preference, other: Member) -> bool:
    """The plain reading of each rule, to check the vectorised filters against."""
    value = preference.value
    match preference.attribute:
        case "age":
            return bool(value["min"] <= other.age <= value["max"])
        case "height":
            return other.height_cm is not None and value["min"] <= other.height_cm <= value["max"]
        case "travel_minutes":
            minutes = pool.travel.get((viewer.area_id or "", other.area_id or ""))
            return minutes is not None and minutes <= value["max"]
        case "intent" | "diet" | "smoking" | "drinking" as name:
            return getattr(other, name) in value["any_of"]
        case "children":
            if "has_children" in value and other.has_children != value["has_children"]:
                return False
            return "any_of" not in value or other.wants_children in value["any_of"]
        case "religion":
            wanted = {v.lower() for v in value["any_of"]}
            return (other.religion or "").lower() in wanted
        case "languages":
            wanted = {v.lower() for v in value["any_of"]}
            return any(language.lower() in wanted for language in other.languages)
        case _:
            return False
