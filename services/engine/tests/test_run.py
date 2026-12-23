from __future__ import annotations

from collections.abc import Iterator
from contextlib import contextmanager
from datetime import date, datetime
from typing import Any
from zoneinfo import ZoneInfo

import pytest
from fastapi.testclient import TestClient

from mila_engine import api
from mila_engine.config import Params, Settings
from mila_engine.events import event_note, event_pairs
from mila_engine.model import Member, Pool
from mila_engine.run import main, next_drop_date, run_weekly

IST = ZoneInfo("Asia/Kolkata")


@pytest.mark.parametrize(
    ("now", "drop"),
    [
        (datetime(2026, 12, 23, 23, 0, tzinfo=IST), date(2026, 12, 24)),  # Wednesday run
        (datetime(2026, 12, 24, 19, 59, tzinfo=IST), date(2026, 12, 24)),
        (datetime(2026, 12, 24, 20, 0, tzinfo=IST), date(2026, 12, 31)),
        (datetime(2026, 12, 25, 9, 0, tzinfo=IST), date(2026, 12, 31)),
        (datetime(2026, 12, 23, 20, 0, tzinfo=ZoneInfo("UTC")), date(2026, 12, 24)),
    ],
)
def test_drop_date(now: datetime, drop: date) -> None:
    assert next_drop_date(now) == drop


def member(member_id: str, gender: str, wants: str) -> Member:
    return Member(id=member_id, gender=gender, interested_in=frozenset({wants}), age=28)


def test_event_picks_need_both_ticks_and_respect_orientation_and_blocks() -> None:
    pool = Pool(
        city_code="t",
        members=[
            member("a", "woman", "man"),
            member("b", "man", "woman"),
            member("c", "man", "woman"),
            member("d", "man", "woman"),
            member("e", "woman", "woman"),
        ],
        questions={},
        excluded={("a", "c")},
    )
    both = [("a", "b"), ("a", "c"), ("a", "e"), ("a", "gone")]
    picks = [*both, *((y, x) for x, y in both), ("a", "d")]
    assert event_pairs(pool, picks) == [("a", "b")]


def test_a_long_event_title_still_fits() -> None:
    assert event_note("Sunday Run", 220) == "You both picked each other at Sunday Run."
    assert event_note("x" * 300, 220) == "You both picked each other at the event."


def test_settings_from_the_environment() -> None:
    with pytest.raises(RuntimeError):
        Settings.from_env({})
    settings = Settings.from_env({"DATABASE_URL": "postgresql://x", "ENGINE_SECRET": ""})
    assert settings.engine_secret is None
    assert settings.note_model is None
    assert Params.from_config({"intro_note_max_chars": 180}).note_max_chars == 180


def client(secret: str | None = "s3cret") -> TestClient:
    return TestClient(api.create_app(Settings("postgresql://unused", engine_secret=secret)))


BODY = {"city_code": "blr", "kind": "weekly"}


def test_the_api_needs_the_shared_secret() -> None:
    assert client().get("/health").json() == {"ok": True}
    assert client().post("/runs", json=BODY).status_code == 401
    assert client().post("/runs", json=BODY, headers={"x-engine-secret": "no"}).status_code == 401
    assert client(None).post("/runs", json=BODY).status_code == 503
    assert client().post("/notes", json={"intro_ids": []}).status_code == 401


def test_a_run_is_accepted_then_carried_out(monkeypatch: pytest.MonkeyPatch) -> None:
    calls: list[Any] = []

    @contextmanager
    def connect(url: str) -> Iterator[str]:
        yield url

    monkeypatch.setattr(api, "connect", connect)
    monkeypatch.setattr(api, "run_weekly", lambda *a, **k: calls.append((*a[2:], k["test"])))
    headers = {"x-engine-secret": "s3cret"}
    assert client().post("/runs", json=BODY, headers=headers).status_code == 202
    manual = {**BODY, "kind": "manual", "test": True}
    assert client().post("/runs", json=manual, headers=headers).status_code == 202
    assert calls == [("blr", "weekly", False), ("blr", "manual", True)]
    for bad in (
        {**BODY, "kind": "event"},
        {**BODY, "kind": "hourly"},
        {"kind": "weekly"},
        {**BODY, "test": True},
        {**manual, "test": "yes"},
    ):
        assert client().post("/runs", json=bad, headers=headers).status_code == 422


@pytest.mark.parametrize("kind", ["weekly", "event"])
def test_only_a_manual_run_can_be_a_test_run(kind: str) -> None:
    with pytest.raises(ValueError, match="manual"):
        run_weekly(None, Settings("postgresql://unused"), "blr", kind, test=True)  # type: ignore[arg-type]
    with pytest.raises(SystemExit):
        main(["--city", "blr", "--test"])
