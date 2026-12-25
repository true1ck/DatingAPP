from __future__ import annotations

import json
import threading
from pathlib import Path

import psycopg
import pytest
from fastapi.testclient import TestClient

from mila_engine import api, report
from mila_engine.config import Settings

# The same cases the Edge Functions' scrubber is held to.
CASES = Path(__file__).parents[3] / "supabase/functions/_shared/scrub_cases.json"


@pytest.fixture(autouse=True)
def fresh_limit() -> None:
    report.reset_limit()


class Sent:
    def __init__(self) -> None:
        self.bodies: list[list[dict[str, object]]] = []
        self.urls: list[str] = []
        self.done = threading.Event()

    def __call__(self, url: str, key: str, body: bytes) -> None:
        self.urls.append(f"{url} {key}")
        self.bodies.append([json.loads(line) for line in body.decode().splitlines()])
        self.done.set()


def test_messages_are_scrubbed_as_the_functions_scrub_them() -> None:
    for case in json.loads(CASES.read_text()):
        assert report.scrub(case["in"]) == case["out"], case["in"]


def test_a_dsn_names_the_address_and_the_key() -> None:
    assert report.parse_dsn("https://pub@o1.example.test/42") == (
        "https://o1.example.test/api/42/envelope/",
        "pub",
    )
    assert report.parse_dsn("https://host.test/7") is None
    assert report.parse_dsn("nonsense") is None


def test_an_error_is_sent_without_values() -> None:
    sent = Sent()
    try:
        raise ValueError("no member asha@example.com with +91 98765 43210")
    except ValueError as error:
        assert report.report(error, "run", "https://k@s.test/1", send=sent)
    assert sent.done.wait(5)
    assert sent.urls == ["https://s.test/api/1/envelope/ k"]
    header, item, event = sent.bodies[0]
    assert item == {"type": "event"} and header["event_id"] == event["event_id"]
    value = event["exception"]["values"][0]  # type: ignore[index]
    assert value["type"] == "ValueError"
    assert value["value"] == "no member [address] with [phone]"
    assert value["stacktrace"]["frames"][-1]["function"] == "test_an_error_is_sent_without_values"
    assert "request" not in event and "user" not in event


def test_a_database_error_says_only_its_code() -> None:
    sent = Sent()
    error = psycopg.errors.UniqueViolation("Key (phone)=(+919812345678) already exists.")
    report.report(error, "run", "https://k@s.test/1", send=sent)
    assert sent.done.wait(5)
    said = json.dumps(sent.bodies[0])
    assert "database error 23505" in said
    assert "9812345678" not in said


def test_nothing_is_sent_without_a_dsn_or_past_the_limit() -> None:
    sent = Sent()
    assert not report.report(RuntimeError("x"), "run", None, send=sent)
    results = [
        report.report(RuntimeError("x"), "run", "https://k@s.test/1", send=sent, now=1000.0)
        for _ in range(40)
    ]
    assert results.count(True) == 30


def test_an_unexpected_error_in_a_request_is_reported(monkeypatch: pytest.MonkeyPatch) -> None:
    reported: list[str] = []
    monkeypatch.setattr(api, "report", lambda error, where, dsn: reported.append(where))

    def broken(url: str) -> None:
        raise RuntimeError("boom")

    monkeypatch.setattr(api, "connect", broken)
    client = TestClient(
        api.create_app(Settings("postgresql://unused", engine_secret="s", sentry_dsn="x")),
        raise_server_exceptions=False,
    )
    response = client.post(
        "/notes",
        headers={"x-engine-secret": "s"},
        json={"intro_ids": ["00000000-0000-4000-8000-000000000001"]},
    )
    assert response.status_code == 500
    assert reported == ["/notes"]
