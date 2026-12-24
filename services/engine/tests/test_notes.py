from __future__ import annotations

import json
from types import SimpleNamespace
from typing import Any, cast

import anthropic
import httpx2
import pytest

from mila_engine.model import Answer, Member, Option, Preference, Question
from mila_engine.notes import Note, NoteJob, NoteWriter, facts, is_acceptable, template_note

QUESTIONS = {
    "religion_importance": Question(
        "religion_importance",
        "single",
        (Option("very", "A lot"),),
        "How much does religion shape your life?",
    ),
    "weekend_style": Question("weekend_style", "multi", (Option("cafes", "Cafés"),), "Weekends?"),
    "written_care": Question("written_care", "written", (), "Something you care about?"),
}


def member(member_id: str, **more: Any) -> Member:
    return Member(
        id=member_id,
        gender="woman",
        interested_in=frozenset({"man"}),
        age=28,
        intent="serious",
        answers={
            "religion_importance": Answer(("very",)),
            "weekend_style": Answer(("cafes",)),
            "written_care": Answer(written="My temple's Sunday kitchen keeps me busy and happy."),
        },
        prompts=[("Friends know me for", "Remembering every birthday")],
        **more,
    )


def job(**more: Any) -> NoteJob:
    return NoteJob(member("secret-id-a", **more), member("secret-id-b", **more), {"values": 0.9})


class FakeMessages:
    def __init__(self, reply: Any) -> None:
        self.reply = reply
        self.calls: list[dict[str, Any]] = []

    def parse(self, **request: Any) -> Any:
        self.calls.append(request)
        if isinstance(self.reply, Exception):
            raise self.reply
        return SimpleNamespace(stop_reason="end_turn", parsed_output=Note(note=self.reply))


def writer(reply: Any, **more: Any) -> tuple[NoteWriter, FakeMessages]:
    messages = FakeMessages(reply)
    client = cast(anthropic.Anthropic, SimpleNamespace(messages=messages))
    return NoteWriter(client, "a-model", 220, **more), messages


def status_error(kind: type[anthropic.APIStatusError], status: int) -> anthropic.APIStatusError:
    request = httpx2.Request("POST", "https://api.anthropic.com/v1/messages")
    return kind("no", response=httpx2.Response(status, request=request), body=None)


def test_a_good_note_is_used() -> None:
    notes, messages = writer("You both like a good café and a slow chat.")
    assert notes.write(job(), QUESTIONS) == "You both like a good café and a slow chat."
    assert notes.from_model == 1
    assert messages.calls[0]["output_config"] == {"effort": "low"}


def test_nothing_identifying_or_sensitive_is_sent() -> None:
    sent = json.dumps(facts(job(), QUESTIONS), ensure_ascii=False)
    assert "Cafés" in sent and "birthday" in sent
    for absent in ("secret-id", "religion", "temple", "28"):
        assert absent not in sent


def test_religion_is_included_only_when_both_hold_it_important() -> None:
    shared = {
        "religion": "Hindu",
        "preferences": {"religion": Preference("religion", "must", {"any_of": ["Hindu"]})},
    }
    assert "temple" in json.dumps(facts(job(**shared), QUESTIONS))
    one_sided = NoteJob(member("a", **shared), member("b", religion="Hindu"), {})
    assert "temple" not in json.dumps(facts(one_sided, QUESTIONS))


@pytest.mark.parametrize(
    "bad",
    [
        "You two are a perfect match!",
        "There's real chemistry here.",
        "You scored 92% together.",
        "I promise you'll get along.",
        "You both go to temple on Sundays.",
        "You both know therapy helps.",
        "Message her on 98765 43210.",
        "Find him at @someone_here.",
        "x" * 221,
        "",
    ],
)
def test_blocked_words_never_reach_a_member(bad: str) -> None:
    notes, _ = writer(bad)
    note = notes.write(job(), QUESTIONS)
    assert note == "You both like a good café and want a serious relationship."
    assert notes.from_model == 0


@pytest.mark.parametrize(
    "failure",
    [
        status_error(anthropic.InternalServerError, 500),
        anthropic.APIConnectionError(request=httpx2.Request("POST", "https://api.anthropic.com")),
        ValueError("not an API error"),
    ],
)
def test_the_template_is_used_when_the_model_errors(failure: Exception) -> None:
    notes, _ = writer(failure)
    if isinstance(failure, ValueError):
        with pytest.raises(ValueError):  # a bug of ours must not be swallowed
            notes.write(job(), QUESTIONS)
        return
    assert notes.write(job(), QUESTIONS).startswith("You both")


def test_it_stops_asking_a_model_that_keeps_failing() -> None:
    notes, messages = writer(status_error(anthropic.InternalServerError, 500), failure_limit=2)
    for _ in range(5):
        notes.write(job(), QUESTIONS)
    assert len(messages.calls) == 2
    refused, calls = writer(status_error(anthropic.AuthenticationError, 401))
    refused.write(job(), QUESTIONS)
    refused.write(job(), QUESTIONS)
    assert len(calls.calls) == 1


def test_without_a_key_every_note_is_the_template() -> None:
    notes = NoteWriter(None, "a-model", 220)
    assert notes.write_all([job(), job()], QUESTIONS) == [template_note(*[member("a")] * 2)] * 2


def test_templates_pass_their_own_rules() -> None:
    one = member("a")
    other = member("b")
    other.intent, other.answers = "not_sure", {}
    for note in (template_note(one, one), template_note(one, other)):
        assert is_acceptable(note, 140)


def test_every_template_speaks_to_both_so_it_can_be_approved_as_it_is() -> None:
    # Match review takes two identical notes that open this way as fine
    # (sameNotes in apps/web/lib/admin/matches.ts).
    one, other = member("a"), member("b")
    other.intent, other.answers = "not_sure", {}
    wants_only = member("c")
    wants_only.answers = {}
    for reader, met in ((one, one), (one, other), (other, one), (one, wants_only)):
        assert template_note(reader, met).startswith(("You both ", "You have enough in common "))
