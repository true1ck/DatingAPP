"""HTTP entry: uvicorn mila_engine.api:create_app --factory

Only the engine-trigger Edge Function calls it, with the shared secret.
"""

from __future__ import annotations

import hmac
import logging
import threading
from collections.abc import Awaitable, Callable
from typing import Annotated, Literal
from uuid import UUID

import pydantic
from fastapi import BackgroundTasks, Depends, FastAPI, Header, HTTPException, Request, Response

from .config import Settings
from .db import connect
from .report import report
from .run import rewrite_notes, run_event, run_weekly

log = logging.getLogger("mila_engine")


class RunRequest(pydantic.BaseModel):
    city_code: str = pydantic.Field(min_length=2, max_length=8)
    kind: Literal["weekly", "event", "manual"]
    event_id: UUID | None = None
    # A run over test members only.
    test: pydantic.StrictBool = False

    @pydantic.model_validator(mode="after")
    def fields_match_the_kind(self) -> RunRequest:
        if (self.kind == "event") != (self.event_id is not None):
            raise ValueError("event_id goes with kind 'event' only")
        if self.test and self.kind != "manual":
            raise ValueError("test goes with kind 'manual' only")
        return self


class NotesRequest(pydantic.BaseModel):
    intro_ids: list[UUID] = pydantic.Field(min_length=1, max_length=100)


def create_app(settings: Settings | None = None) -> FastAPI:
    config = settings or Settings.from_env()
    logging.basicConfig(level=logging.INFO)
    app = FastAPI(title="Mila matching engine", docs_url=None, redoc_url=None, openapi_url=None)

    @app.middleware("http")
    async def report_errors(
        request: Request, call_next: Callable[[Request], Awaitable[Response]]
    ) -> Response:
        try:
            return await call_next(request)
        except Exception as error:
            report(error, request.url.path, config.sentry_dsn)
            raise

    def authorised(x_engine_secret: Annotated[str, Header()] = "") -> None:
        if not config.engine_secret:
            raise HTTPException(503, "ENGINE_SECRET is not set")
        if not hmac.compare_digest(x_engine_secret.encode(), config.engine_secret.encode()):
            raise HTTPException(401, "bad secret")

    # One run at a time, so that the container's memory limit has to hold the
    # largest city and not all of them at once.
    turn = threading.Lock()

    def run(request: RunRequest) -> None:
        try:
            with turn, connect(config.database_url) as conn:
                if request.event_id:
                    result = run_event(conn, config, str(request.event_id))
                else:
                    result = run_weekly(
                        conn, config, request.city_code, request.kind, test=request.test
                    )
            log.info("run finished: %s", result)
        except Exception as error:
            log.error("run failed for %s: %s", request.city_code, type(error).__name__)
            report(error, "run", config.sentry_dsn)

    @app.get("/health")
    def health() -> dict[str, bool]:
        return {"ok": True}

    # A run can outlast the caller's timeout, so it is answered at once and the
    # result shows up in the admin tool.
    @app.post("/runs", status_code=202, dependencies=[Depends(authorised)])
    def runs(request: RunRequest, tasks: BackgroundTasks) -> dict[str, bool]:
        tasks.add_task(run, request)
        return {"accepted": True}

    @app.post("/notes", dependencies=[Depends(authorised)])
    def notes(request: NotesRequest) -> dict[str, object]:
        with connect(config.database_url) as conn:
            return rewrite_notes(conn, config, [str(i) for i in request.intro_ids])

    return app
