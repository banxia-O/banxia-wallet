"""SQLite 数据库连接、Schema 初始化与串行写事务管理。"""

from __future__ import annotations

import sqlite3
import threading
from contextlib import contextmanager
from pathlib import Path
from typing import Iterator

from .constants import DEFAULT_CATEGORIES
from .dates import now_iso

SCHEMA_SQL = """
CREATE TABLE IF NOT EXISTS meta (
    key TEXT PRIMARY KEY,
    int_value INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS categories (
    id TEXT PRIMARY KEY,
    kind TEXT NOT NULL CHECK(kind IN ('expense', 'income')),
    name TEXT NOT NULL,
    sort_order INTEGER NOT NULL DEFAULT 100,
    is_archived INTEGER NOT NULL DEFAULT 0 CHECK(is_archived IN (0, 1)),
    updated_at TEXT NOT NULL,
    server_seq INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_categories_seq ON categories(server_seq);

CREATE TABLE IF NOT EXISTS entries (
    id TEXT PRIMARY KEY,
    entry_type TEXT NOT NULL CHECK(entry_type IN ('expense', 'income', 'refund')),
    amount_cents INTEGER NOT NULL CHECK(amount_cents > 0),
    category_id TEXT NOT NULL REFERENCES categories(id),
    entry_date TEXT NOT NULL,
    channel TEXT CHECK(channel IS NULL OR channel IN ('alipay', 'wechat', 'bank')),
    channel_note TEXT NOT NULL DEFAULT '',
    note TEXT NOT NULL DEFAULT '',
    source TEXT NOT NULL CHECK(source IN ('manual', 'agent', 'recurring')),
    recurring_occurrence_key TEXT,
    deleted_at TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    server_seq INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_entries_date ON entries(entry_date);
CREATE INDEX IF NOT EXISTS idx_entries_seq ON entries(server_seq);
CREATE INDEX IF NOT EXISTS idx_entries_occ ON entries(recurring_occurrence_key);

CREATE TABLE IF NOT EXISTS recurring_templates (
    id TEXT PRIMARY KEY,
    entry_type TEXT NOT NULL CHECK(entry_type IN ('expense', 'income')),
    amount_cents INTEGER NOT NULL CHECK(amount_cents > 0),
    category_id TEXT NOT NULL REFERENCES categories(id),
    start_date TEXT NOT NULL,
    frequency_unit TEXT NOT NULL DEFAULT 'month' CHECK(frequency_unit IN ('day', 'week', 'month')),
    interval_count INTEGER NOT NULL DEFAULT 1 CHECK(interval_count >= 1),
    anchor_day INTEGER NOT NULL CHECK(anchor_day BETWEEN 1 AND 31),
    interval_months INTEGER NOT NULL CHECK(interval_months >= 1),
    next_run_date TEXT NOT NULL,
    channel TEXT CHECK(channel IS NULL OR channel IN ('alipay', 'wechat', 'bank')),
    channel_note TEXT NOT NULL DEFAULT '',
    note TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL CHECK(status IN ('active', 'paused', 'ended')),
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    server_seq INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_templates_seq ON recurring_templates(server_seq);
CREATE INDEX IF NOT EXISTS idx_templates_due ON recurring_templates(status, next_run_date);

CREATE TABLE IF NOT EXISTS recurring_occurrences (
    occurrence_key TEXT PRIMARY KEY,
    template_id TEXT NOT NULL REFERENCES recurring_templates(id),
    scheduled_date TEXT NOT NULL,
    resolution TEXT NOT NULL CHECK(resolution IN ('generated', 'manual_linked')),
    entry_id TEXT NOT NULL REFERENCES entries(id),
    created_at TEXT NOT NULL,
    server_seq INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_occ_seq ON recurring_occurrences(server_seq);
CREATE INDEX IF NOT EXISTS idx_occ_tpl ON recurring_occurrences(template_id, scheduled_date);

CREATE TABLE IF NOT EXISTS processed_ops (
    op_id TEXT PRIMARY KEY,
    actor TEXT NOT NULL,
    op_type TEXT NOT NULL,
    entity_id TEXT NOT NULL,
    response_json TEXT NOT NULL,
    created_at TEXT NOT NULL
);
"""


class Database:
    """线程安全的单账本 SQLite 管理器（WAL 模式 + 进程内串行写锁）。"""

    def __init__(self, db_path: Path) -> None:
        self.db_path = Path(db_path)
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self._write_lock = threading.RLock()
        self.init_schema()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(
            str(self.db_path),
            timeout=10.0,
            isolation_level=None,
            check_same_thread=False,
        )
        conn.row_factory = sqlite3.Row
        conn.execute("PRAGMA journal_mode=WAL;")
        conn.execute("PRAGMA synchronous=NORMAL;")
        conn.execute("PRAGMA foreign_keys=ON;")
        conn.execute("PRAGMA busy_timeout=5000;")
        return conn

    @contextmanager
    def read_conn(self) -> Iterator[sqlite3.Connection]:
        conn = self._connect()
        try:
            yield conn
        finally:
            conn.close()

    @contextmanager
    def write_tx(self) -> Iterator[sqlite3.Connection]:
        with self._write_lock:
            conn = self._connect()
            try:
                conn.execute("BEGIN IMMEDIATE;")
                yield conn
                conn.execute("COMMIT;")
            except Exception:
                try:
                    conn.execute("ROLLBACK;")
                except sqlite3.Error:
                    pass
                raise
            finally:
                conn.close()

    @staticmethod
    def next_seq(conn: sqlite3.Connection) -> int:
        conn.execute(
            "UPDATE meta SET int_value = int_value + 1 WHERE key = 'server_seq';"
        )
        row = conn.execute(
            "SELECT int_value FROM meta WHERE key = 'server_seq';"
        ).fetchone()
        assert row is not None
        return int(row["int_value"])

    @staticmethod
    def current_seq(conn: sqlite3.Connection) -> int:
        row = conn.execute(
            "SELECT int_value FROM meta WHERE key = 'server_seq';"
        ).fetchone()
        return int(row["int_value"]) if row is not None else 0

    def init_schema(self) -> None:
        with self._write_lock:
            conn = self._connect()
            try:
                conn.executescript(SCHEMA_SQL)
                conn.execute("BEGIN IMMEDIATE;")
                # 向后兼容升级：为旧版 recurring_templates 自动补齐每日/每周周期字段
                existing_cols = {
                    row["name"]
                    for row in conn.execute(
                        "PRAGMA table_info(recurring_templates);"
                    ).fetchall()
                }
                if "frequency_unit" not in existing_cols:
                    conn.execute(
                        "ALTER TABLE recurring_templates ADD COLUMN frequency_unit TEXT NOT NULL DEFAULT 'month';"
                    )
                if "interval_count" not in existing_cols:
                    conn.execute(
                        "ALTER TABLE recurring_templates ADD COLUMN interval_count INTEGER NOT NULL DEFAULT 1;"
                    )
                    conn.execute(
                        "UPDATE recurring_templates SET interval_count = interval_months;"
                    )
                conn.execute(
                    "INSERT OR IGNORE INTO meta(key, int_value) VALUES ('server_seq', 0);"
                )
                ts = now_iso()
                for cat_id, kind, name, sort_order in DEFAULT_CATEGORIES:
                    exists = conn.execute(
                        "SELECT 1 FROM categories WHERE id = ?;", (cat_id,)
                    ).fetchone()
                    if exists is None:
                        seq = self.next_seq(conn)
                        conn.execute(
                            """
                            INSERT INTO categories(id, kind, name, sort_order, is_archived, updated_at, server_seq)
                            VALUES (?, ?, ?, ?, 0, ?, ?);
                            """,
                            (cat_id, kind, name, sort_order, ts, seq),
                        )
                conn.execute("COMMIT;")
            except Exception:
                try:
                    conn.execute("ROLLBACK;")
                except sqlite3.Error:
                    pass
                raise
            finally:
                conn.close()
