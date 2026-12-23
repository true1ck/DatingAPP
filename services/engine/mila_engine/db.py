"""Connections. The URL is a privileged Postgres connection string: keep it secret."""

from __future__ import annotations

from typing import Any

import psycopg
from psycopg.rows import DictRow, dict_row

Connection = psycopg.Connection[DictRow]


def connect(url: str) -> Connection:
    # Autocommit, so that each write is exactly the transaction it declares.
    return psycopg.connect(url, autocommit=True, row_factory=dict_row, connect_timeout=15)


def rows(conn: Connection, query: str, params: tuple[Any, ...] = ()) -> list[DictRow]:
    return conn.execute(query.encode(), params).fetchall()
