"""Errors sent to Sentry when SENTRY_DSN is set (plan section 19).

The kind of error, its message scrubbed of anything that may be a person's, and
where in the code it happened. A database error's message is left out whole: it
can quote rows. No request, no user, no local variables. A plain HTTP call, so
no SDK adds more. The same rules as supabase/functions/_shared/report.ts.
"""

from __future__ import annotations

import json
import logging
import re
import threading
import time
import traceback
import urllib.request
import uuid
from collections.abc import Callable
from datetime import UTC, datetime
from typing import Any
from urllib.parse import urlsplit

log = logging.getLogger("mila_engine")

_RULES: tuple[tuple[str, str], ...] = (
    (r"[\w.+-]+@[\w-]+(?:\.[\w-]+)*", "[address]"),
    (r"\beyJ[\w-]+\.[\w-]+\.[\w-]+", "[token]"),
    (r"(?i)\b(Bearer|Basic)\s+\S+", r"\1 [token]"),
    (r"\b(?:sk|rk|rzp|sb_secret|sb_publishable|whsec)[-_][\w-]{6,}", "[key]"),
    (r"\?[^\s\"'`]+", "?[query]"),
    (r"\(([^()]*)\)=\(([^()]*)\)", r"(\1)=([value])"),
    (r"\"[^\"]*\"|'[^']*'|`[^`]*`|“[^”]*”", "[text]"),
    # A quote with no end: what follows may be someone's words.
    (r"[\"`“].*$", "[text]"),
    (r"(?<![\w-])\+?\d(?:[ -]?\d){9,14}(?![\w-])", "[phone]"),
    (r"(?<![\w-])\d{6,}(?![\w-])", "[number]"),
)

# A broken loop must not send thousands: 30 a minute.
_LIMIT = 30
_lock = threading.Lock()
_window_start = 0.0
_sent = 0


def scrub(text: str) -> str:
    # Database errors carry the row's values on the lines after the first.
    text = text.split("\n")[0]
    for pattern, replacement in _RULES:
        text = re.sub(pattern, replacement, text)
    return text[:300]


def parse_dsn(dsn: str) -> tuple[str, str] | None:
    """The address to post to, and the key."""
    parts = urlsplit(dsn)
    path = [p for p in parts.path.split("/") if p]
    if parts.scheme not in ("http", "https") or not parts.username or not path:
        return None
    host = parts.netloc.rsplit("@", 1)[-1]
    prefix = "".join(f"/{p}" for p in path[:-1])
    return f"{parts.scheme}://{host}{prefix}/api/{path[-1]}/envelope/", parts.username


def _message(error: BaseException) -> str:
    if type(error).__module__.startswith("psycopg"):
        state = getattr(error, "sqlstate", None)
        return f"database error {state}" if state else "database error"
    return scrub(str(error))


def _frames(error: BaseException) -> list[dict[str, Any]]:
    """Oldest call first, as Sentry reads them; no source lines or variables."""
    return [
        {
            "function": frame.name,
            # From the package down, so that no path of the machine goes along.
            "filename": re.sub(
                r"^.*/(?=mila_engine/|site-packages/|lib/python)", "", frame.filename
            ),
            "lineno": frame.lineno,
        }
        for frame in traceback.extract_tb(error.__traceback__)[-50:]
    ]


def _post(url: str, key: str, body: bytes) -> None:
    request = urllib.request.Request(
        url,
        data=body,
        headers={
            "content-type": "application/x-sentry-envelope",
            "x-sentry-auth": f"Sentry sentry_version=7, sentry_client=mila/1, sentry_key={key}",
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=3):
            pass
    except Exception:
        log.warning("error report failed")


def reset_limit() -> None:
    global _window_start, _sent
    _window_start, _sent = 0.0, 0


def report(
    error: BaseException,
    where: str,
    dsn: str | None,
    send: Callable[[str, str, bytes], None] = _post,
    now: float | None = None,
) -> bool:
    """Sends in the background; True when something was sent. Never raises."""
    global _window_start, _sent
    target = parse_dsn(dsn) if dsn else None
    if not target:
        return False
    now = time.time() if now is None else now
    with _lock:
        if now - _window_start >= 60 or now < _window_start:
            _window_start, _sent = now, 0
        if _sent >= _LIMIT:
            return False
        _sent += 1
    event_id = uuid.uuid4().hex
    event = {
        "event_id": event_id,
        "timestamp": now,
        "platform": "python",
        "level": "error",
        "environment": "production",
        "tags": {"service": "engine", "function": where},
        "exception": {
            "values": [
                {
                    "type": type(error).__name__,
                    "value": _message(error),
                    "stacktrace": {"frames": _frames(error)},
                }
            ]
        },
    }
    header = {"event_id": event_id, "sent_at": datetime.fromtimestamp(now, UTC).isoformat()}
    body = "".join(json.dumps(line) + "\n" for line in (header, {"type": "event"}, event))
    # Not a daemon: a command that fails still gets its report out before it exits.
    threading.Thread(target=send, args=(*target, body.encode())).start()
    return True
