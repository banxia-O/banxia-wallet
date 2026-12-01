"""核心账本业务服务：幂等同步、月度汇总核算、周期记账引擎与 Agent 代记。"""

from __future__ import annotations

import json
import sqlite3
import uuid
from typing import Any

from .constants import (
    CATEGORY_KINDS,
    CHANNELS,
    DEFAULT_EXPENSE_OTHER_ID,
    DEFAULT_INCOME_OTHER_ID,
    ENTRY_TYPES,
)
from .dates import (
    advance_months_anchored,
    advance_schedule,
    compute_scheduled_date,
    now_iso,
    parse_date_strict,
    today_beijing_str,
    validate_month_strict,
)
from .db import Database
from .models import (
    AgentAddEntryIn,
    AgentAddEntryOut,
    CategoryOut,
    EntryOut,
    ExpenseCategorySummary,
    IncomeCategorySummary,
    MAX_CENTS,
    MonthlySummaryOut,
    RecurringCreateIn,
    RecurringLinkManualIn,
    RecurringOccurrenceOut,
    RecurringTemplateOut,
    RecurringUpdateIn,
    SyncOpResult,
    SyncOperationIn,
    SyncPullResponse,
    SyncPushResponse,
)


class LedgerError(ValueError):
    """客户端输入或账务约束不满足时抛出的业务异常（映射 HTTP 400/404）。"""

    def __init__(self, message: str, status_code: int = 400) -> None:
        super().__init__(message)
        self.message = message
        self.status_code = status_code


class LedgerService:
    def __init__(self, db: Database) -> None:
        self.db = db

    # ---------------- 内部行序列化与校验 ----------------

    @staticmethod
    def _row_to_category(row: sqlite3.Row) -> CategoryOut:
        return CategoryOut(
            id=row["id"],
            kind=row["kind"],
            name=row["name"],
            sort_order=int(row["sort_order"]),
            is_archived=bool(row["is_archived"]),
            updated_at=row["updated_at"],
            server_seq=int(row["server_seq"]),
        )

    @staticmethod
    def _row_to_entry(row: sqlite3.Row) -> EntryOut:
        return EntryOut(
            id=row["id"],
            entry_type=row["entry_type"],
            amount_cents=int(row["amount_cents"]),
            category_id=row["category_id"],
            entry_date=row["entry_date"],
            channel=row["channel"],
            channel_note=row["channel_note"] or "",
            note=row["note"] or "",
            source=row["source"],
            recurring_occurrence_key=row["recurring_occurrence_key"],
            deleted_at=row["deleted_at"],
            created_at=row["created_at"],
            updated_at=row["updated_at"],
            server_seq=int(row["server_seq"]),
        )

    @staticmethod
    def _row_to_template(row: sqlite3.Row) -> RecurringTemplateOut:
        keys = row.keys()
        freq = (row["frequency_unit"] if "frequency_unit" in keys else None) or "month"
        icount = (
            int(row["interval_count"])
            if "interval_count" in keys and row["interval_count"] is not None
            else int(row["interval_months"])
        )
        return RecurringTemplateOut(
            id=row["id"],
            entry_type=row["entry_type"],
            amount_cents=int(row["amount_cents"]),
            category_id=row["category_id"],
            start_date=row["start_date"],
            frequency_unit=freq,
            interval_count=icount,
            anchor_day=int(row["anchor_day"]),
            interval_months=int(row["interval_months"]),
            next_run_date=row["next_run_date"],
            channel=row["channel"],
            channel_note=row["channel_note"] or "",
            note=row["note"] or "",
            status=row["status"],
            created_at=row["created_at"],
            updated_at=row["updated_at"],
            server_seq=int(row["server_seq"]),
        )

    @staticmethod
    def _row_to_occurrence(row: sqlite3.Row) -> RecurringOccurrenceOut:
        return RecurringOccurrenceOut(
            occurrence_key=row["occurrence_key"],
            template_id=row["template_id"],
            scheduled_date=row["scheduled_date"],
            resolution=row["resolution"],
            entry_id=row["entry_id"],
            created_at=row["created_at"],
            server_seq=int(row["server_seq"]),
        )

    @staticmethod
    def _expected_category_kind(entry_type: str) -> str:
        # 支出与退款均关联支出大类（退款冲减对应支出分类）
        return "income" if entry_type == "income" else "expense"

    def _validate_category_for_entry(
        self, conn: sqlite3.Connection, category_id: str, entry_type: str
    ) -> sqlite3.Row:
        cat = conn.execute(
            "SELECT * FROM categories WHERE id = ?;", (category_id,)
        ).fetchone()
        if cat is None:
            raise LedgerError(f"分类不存在: {category_id}", status_code=400)
        expected_kind = self._expected_category_kind(entry_type)
        if cat["kind"] != expected_kind:
            raise LedgerError(
                f"流水类型 {entry_type} 不能绑定 {cat['kind']} 类型的分类 ({cat['name']})",
                status_code=400,
            )
        return cat

    @staticmethod
    def _clean_channel(raw: Any) -> str | None:
        if raw is None:
            return None
        if not isinstance(raw, str):
            raise LedgerError("channel 必须是字符串或 null")
        val = raw.strip()
        if not val:
            return None
        if val not in CHANNELS:
            raise LedgerError(f"非法渠道: {val!r}")
        return val

    # ---------------- 周期记账引擎 ----------------

    def run_due_recurring(self, as_of_date: str | None = None) -> list[EntryOut]:
        """按北京时间（或指定测试日期）推进所有已到期的 active 周期模板。

        用 (template_id + ':' + scheduled_date) 严格幂等保证重启/重试绝不重复入账。
        """
        target_str = as_of_date or today_beijing_str()
        target_date = parse_date_strict(target_str)
        generated_entries: list[EntryOut] = []

        with self.db.write_tx() as conn:
            due_templates = conn.execute(
                """
                SELECT * FROM recurring_templates
                WHERE status = 'active' AND next_run_date <= ?
                ORDER BY next_run_date ASC, id ASC;
                """,
                (target_str,),
            ).fetchall()

            for tpl in due_templates:
                tpl_id = tpl["id"]
                freq = tpl["frequency_unit"] or "month"
                icount = int(tpl["interval_count"] or tpl["interval_months"])
                anchor_day = int(tpl["anchor_day"])
                cur_date = parse_date_strict(tpl["next_run_date"])
                ts = now_iso()

                while cur_date <= target_date:
                    sched_str = cur_date.isoformat()
                    occ_key = f"{tpl_id}:{sched_str}"
                    existing_occ = conn.execute(
                        "SELECT 1 FROM recurring_occurrences WHERE occurrence_key = ?;",
                        (occ_key,),
                    ).fetchone()

                    if existing_occ is None:
                        entry_id = str(uuid.uuid4())
                        entry_seq = self.db.next_seq(conn)
                        conn.execute(
                            """
                            INSERT INTO entries(
                                id, entry_type, amount_cents, category_id, entry_date,
                                channel, channel_note, note, source,
                                recurring_occurrence_key, deleted_at, created_at, updated_at, server_seq
                            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'recurring', ?, NULL, ?, ?, ?);
                            """,
                            (
                                entry_id,
                                tpl["entry_type"],
                                int(tpl["amount_cents"]),
                                tpl["category_id"],
                                sched_str,
                                tpl["channel"],
                                tpl["channel_note"] or "",
                                tpl["note"] or "",
                                occ_key,
                                ts,
                                ts,
                                entry_seq,
                            ),
                        )
                        occ_seq = self.db.next_seq(conn)
                        conn.execute(
                            """
                            INSERT INTO recurring_occurrences(
                                occurrence_key, template_id, scheduled_date,
                                resolution, entry_id, created_at, server_seq
                            ) VALUES (?, ?, ?, 'generated', ?, ?, ?);
                            """,
                            (occ_key, tpl_id, sched_str, entry_id, ts, occ_seq),
                        )
                        entry_row = conn.execute(
                            "SELECT * FROM entries WHERE id = ?;", (entry_id,)
                        ).fetchone()
                        assert entry_row is not None
                        generated_entries.append(self._row_to_entry(entry_row))

                    cur_date = advance_schedule(
                        cur_date, freq, icount, anchor_day
                    )

                tpl_seq = self.db.next_seq(conn)
                conn.execute(
                    """
                    UPDATE recurring_templates
                    SET next_run_date = ?, updated_at = ?, server_seq = ?
                    WHERE id = ?;
                    """,
                    (cur_date.isoformat(), ts, tpl_seq, tpl_id),
                )

        return generated_entries

    def create_recurring_template(
        self, req: RecurringCreateIn, as_of_date: str | None = None
    ) -> RecurringTemplateOut:
        start_dt = parse_date_strict(req.start_date)
        freq = req.frequency_unit
        icount = (
            req.interval_count
            if req.interval_count is not None
            else req.interval_months
        )
        anchor_day = req.anchor_day if req.anchor_day is not None else start_dt.day

        if freq == "month":
            first_run_dt = compute_scheduled_date(
                start_dt.year, start_dt.month, anchor_day
            )
            if first_run_dt < start_dt:
                first_run_dt = advance_months_anchored(
                    first_run_dt, icount, anchor_day
                )
        else:
            first_run_dt = start_dt

        # 防止误选过去年份导致每日/每周一次性暴增数百条流水
        target_today = parse_date_strict(as_of_date or today_beijing_str())
        probe_dt = first_run_dt
        backfill_cnt = 0
        while probe_dt <= target_today:
            backfill_cnt += 1
            if backfill_cnt > 120:
                raise LedgerError(
                    "首次入账日期过早（单次需补账超过 120 期），请确认首次日期年份是否选错",
                    status_code=400,
                )
            probe_dt = advance_schedule(probe_dt, freq, icount, anchor_day)

        compat_months = icount if freq == "month" else 1
        tpl_id = (req.id or "").strip() or str(uuid.uuid4())
        ts = now_iso()

        with self.db.write_tx() as conn:
            self._validate_category_for_entry(conn, req.category_id, req.entry_type)
            existing = conn.execute(
                "SELECT * FROM recurring_templates WHERE id = ?;", (tpl_id,)
            ).fetchone()
            if existing is not None:
                return self._row_to_template(existing)

            seq = self.db.next_seq(conn)
            conn.execute(
                """
                INSERT INTO recurring_templates(
                    id, entry_type, amount_cents, category_id,
                    start_date, frequency_unit, interval_count, anchor_day, interval_months, next_run_date,
                    channel, channel_note, note, status,
                    created_at, updated_at, server_seq
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'active', ?, ?, ?);
                """,
                (
                    tpl_id,
                    req.entry_type,
                    req.amount_cents,
                    req.category_id,
                    req.start_date,
                    freq,
                    icount,
                    anchor_day,
                    compat_months,
                    first_run_dt.isoformat(),
                    req.channel,
                    req.channel_note.strip(),
                    req.note.strip(),
                    ts,
                    ts,
                    seq,
                ),
            )

        # 若首次入账日已到期（如当天），立即生成当期流水
        self.run_due_recurring(as_of_date=as_of_date)

        with self.db.read_conn() as conn:
            row = conn.execute(
                "SELECT * FROM recurring_templates WHERE id = ?;", (tpl_id,)
            ).fetchone()
            assert row is not None
            return self._row_to_template(row)

    def update_recurring_template(
        self,
        template_id: str,
        req: RecurringUpdateIn,
        as_of_date: str | None = None,
    ) -> RecurringTemplateOut:
        target_today = parse_date_strict(as_of_date or today_beijing_str())
        ts = now_iso()

        with self.db.write_tx() as conn:
            tpl = conn.execute(
                "SELECT * FROM recurring_templates WHERE id = ?;", (template_id,)
            ).fetchone()
            if tpl is None:
                raise LedgerError(f"周期模板不存在: {template_id}", status_code=404)

            if tpl["status"] == "ended" and req.status not in (None, "ended"):
                raise LedgerError("已结束的周期模板不可重新启用，请新建模板", status_code=400)

            new_category_id = req.category_id or tpl["category_id"]
            self._validate_category_for_entry(conn, new_category_id, tpl["entry_type"])

            new_amount = (
                req.amount_cents
                if req.amount_cents is not None
                else int(tpl["amount_cents"])
            )
            new_freq = req.frequency_unit or (tpl["frequency_unit"] or "month")
            old_icount = int(tpl["interval_count"] or tpl["interval_months"])
            if req.interval_count is not None:
                new_icount = req.interval_count
            elif req.interval_months is not None:
                new_icount = req.interval_months
            else:
                new_icount = old_icount
            new_compat_months = new_icount if new_freq == "month" else 1

            new_anchor = (
                req.anchor_day if req.anchor_day is not None else int(tpl["anchor_day"])
            )
            new_status = req.status or tpl["status"]
            new_channel = (
                tpl["channel"]
                if req.channel == "__UNSET__"
                else self._clean_channel(req.channel)
            )
            new_channel_note = (
                req.channel_note.strip()
                if req.channel_note is not None
                else (tpl["channel_note"] or "")
            )
            new_note = (
                req.note.strip() if req.note is not None else (tpl["note"] or "")
            )

            if req.next_run_date is not None:
                next_dt = parse_date_strict(req.next_run_date)
            else:
                next_dt = parse_date_strict(tpl["next_run_date"])
                # 按月模板若修改了 anchor_day 但未显式指定 next_run_date，重新对齐同月锚定日
                if new_freq == "month" and req.anchor_day is not None:
                    reanchored = compute_scheduled_date(
                        next_dt.year, next_dt.month, new_anchor
                    )
                    if reanchored < target_today and tpl["status"] == "active":
                        reanchored = advance_months_anchored(
                            reanchored, new_icount, new_anchor
                        )
                    next_dt = reanchored

                # 从 paused 恢复为 active 时，跳过暂停期间的过期期次（暂停期不补账）
                if tpl["status"] == "paused" and new_status == "active":
                    while next_dt < target_today:
                        next_dt = advance_schedule(
                            next_dt, new_freq, new_icount, new_anchor
                        )

            seq = self.db.next_seq(conn)
            conn.execute(
                """
                UPDATE recurring_templates
                SET amount_cents = ?,
                    category_id = ?,
                    frequency_unit = ?,
                    interval_count = ?,
                    anchor_day = ?,
                    interval_months = ?,
                    next_run_date = ?,
                    channel = ?,
                    channel_note = ?,
                    note = ?,
                    status = ?,
                    updated_at = ?,
                    server_seq = ?
                WHERE id = ?;
                """,
                (
                    new_amount,
                    new_category_id,
                    new_freq,
                    new_icount,
                    new_anchor,
                    new_compat_months,
                    next_dt.isoformat(),
                    new_channel,
                    new_channel_note,
                    new_note,
                    new_status,
                    ts,
                    seq,
                    template_id,
                ),
            )

        if new_status == "active":
            self.run_due_recurring(as_of_date=as_of_date)

        with self.db.read_conn() as conn:
            row = conn.execute(
                "SELECT * FROM recurring_templates WHERE id = ?;", (template_id,)
            ).fetchone()
            assert row is not None
            return self._row_to_template(row)

    def link_manual_occurrence(
        self, template_id: str, req: RecurringLinkManualIn
    ) -> tuple[RecurringTemplateOut, RecurringOccurrenceOut]:
        """将周期模板某一期标记为「已手记」并关联已有流水。

        若该期此前已被定时器自动生成流水，则在同事务内原子软删除自动流水并替换为手记流水。
        """
        ts = now_iso()
        with self.db.write_tx() as conn:
            tpl = conn.execute(
                "SELECT * FROM recurring_templates WHERE id = ?;", (template_id,)
            ).fetchone()
            if tpl is None:
                raise LedgerError(f"周期模板不存在: {template_id}", status_code=404)

            entry = conn.execute(
                "SELECT * FROM entries WHERE id = ?;", (req.entry_id,)
            ).fetchone()
            if entry is None or entry["deleted_at"] is not None:
                raise LedgerError("要关联的手记流水不存在或已删除", status_code=404)
            if entry["entry_type"] != tpl["entry_type"]:
                raise LedgerError(
                    f"手记流水类型 ({entry['entry_type']}) 与周期模板类型 ({tpl['entry_type']}) 不一致",
                    status_code=400,
                )

            sched_str = req.scheduled_date or tpl["next_run_date"]
            parse_date_strict(sched_str)
            occ_key = f"{template_id}:{sched_str}"

            existing_occ = conn.execute(
                "SELECT * FROM recurring_occurrences WHERE occurrence_key = ?;",
                (occ_key,),
            ).fetchone()

            if existing_occ is not None:
                old_entry_id = existing_occ["entry_id"]
                if (
                    existing_occ["resolution"] == "generated"
                    and old_entry_id != req.entry_id
                ):
                    del_seq = self.db.next_seq(conn)
                    conn.execute(
                        """
                        UPDATE entries
                        SET deleted_at = ?, updated_at = ?, server_seq = ?
                        WHERE id = ? AND deleted_at IS NULL;
                        """,
                        (ts, ts, del_seq, old_entry_id),
                    )
                occ_seq = self.db.next_seq(conn)
                conn.execute(
                    """
                    UPDATE recurring_occurrences
                    SET resolution = 'manual_linked', entry_id = ?, server_seq = ?
                    WHERE occurrence_key = ?;
                    """,
                    (req.entry_id, occ_seq, occ_key),
                )
            else:
                occ_seq = self.db.next_seq(conn)
                conn.execute(
                    """
                    INSERT INTO recurring_occurrences(
                        occurrence_key, template_id, scheduled_date,
                        resolution, entry_id, created_at, server_seq
                    ) VALUES (?, ?, ?, 'manual_linked', ?, ?, ?);
                    """,
                    (occ_key, template_id, sched_str, req.entry_id, ts, occ_seq),
                )

            entry_seq = self.db.next_seq(conn)
            conn.execute(
                """
                UPDATE entries
                SET recurring_occurrence_key = ?, updated_at = ?, server_seq = ?
                WHERE id = ?;
                """,
                (occ_key, ts, entry_seq, req.entry_id),
            )

            # 若关联的正是当前 next_run_date，把模板推进到下一周期
            if sched_str == tpl["next_run_date"]:
                next_dt = advance_schedule(
                    parse_date_strict(sched_str),
                    tpl["frequency_unit"] or "month",
                    int(tpl["interval_count"] or tpl["interval_months"]),
                    int(tpl["anchor_day"]),
                )
                tpl_seq = self.db.next_seq(conn)
                conn.execute(
                    """
                    UPDATE recurring_templates
                    SET next_run_date = ?, updated_at = ?, server_seq = ?
                    WHERE id = ?;
                    """,
                    (next_dt.isoformat(), ts, tpl_seq, template_id),
                )

            updated_tpl = conn.execute(
                "SELECT * FROM recurring_templates WHERE id = ?;", (template_id,)
            ).fetchone()
            updated_occ = conn.execute(
                "SELECT * FROM recurring_occurrences WHERE occurrence_key = ?;",
                (occ_key,),
            ).fetchone()
            assert updated_tpl is not None and updated_occ is not None
            return (
                self._row_to_template(updated_tpl),
                self._row_to_occurrence(updated_occ),
            )

    def list_recurring_templates(self) -> list[RecurringTemplateOut]:
        with self.db.read_conn() as conn:
            rows = conn.execute(
                "SELECT * FROM recurring_templates ORDER BY status ASC, next_run_date ASC, created_at DESC;"
            ).fetchall()
            return [self._row_to_template(r) for r in rows]

    # ---------------- 客户端同步 Push / Pull ----------------

    def push_operations(self, operations: list[SyncOperationIn]) -> SyncPushResponse:
        results: list[SyncOpResult] = []
        with self.db.write_tx() as conn:
            for op in operations:
                dup = conn.execute(
                    "SELECT response_json FROM processed_ops WHERE op_id = ?;",
                    (op.op_id,),
                ).fetchone()
                if dup is not None:
                    saved = json.loads(dup["response_json"])
                    results.append(
                        SyncOpResult(
                            op_id=op.op_id,
                            status="duplicate",
                            entity_id=saved["entity_id"],
                            server_seq=int(saved["server_seq"]),
                        )
                    )
                    continue

                entity_id, seq = self._apply_single_op(conn, op)
                ts = now_iso()
                resp_payload = {"entity_id": entity_id, "server_seq": seq}
                conn.execute(
                    """
                    INSERT INTO processed_ops(op_id, actor, op_type, entity_id, response_json, created_at)
                    VALUES (?, 'app', ?, ?, ?, ?);
                    """,
                    (
                        op.op_id,
                        op.op_type,
                        entity_id,
                        json.dumps(resp_payload),
                        ts,
                    ),
                )
                results.append(
                    SyncOpResult(
                        op_id=op.op_id,
                        status="applied",
                        entity_id=entity_id,
                        server_seq=seq,
                    )
                )

            final_seq = self.db.current_seq(conn)
        return SyncPushResponse(server_seq=final_seq, results=results)

    def _apply_single_op(
        self, conn: sqlite3.Connection, op: SyncOperationIn
    ) -> tuple[str, int]:
        p = op.payload
        ts = now_iso()

        if op.op_type == "upsert_entry":
            entry_id = str(p.get("id") or "").strip()
            if not entry_id:
                raise LedgerError("upsert_entry 缺少 id")
            entry_type = str(p.get("entry_type") or "").strip()
            if entry_type not in ENTRY_TYPES:
                raise LedgerError(f"非法 entry_type: {entry_type!r}")
            try:
                amount_cents = int(p["amount_cents"])
            except (KeyError, TypeError, ValueError) as exc:
                raise LedgerError("amount_cents 必须是正整数分") from exc
            if not (0 < amount_cents <= MAX_CENTS):
                raise LedgerError(f"amount_cents 超出有效范围: {amount_cents}")

            category_id = str(p.get("category_id") or "").strip()
            self._validate_category_for_entry(conn, category_id, entry_type)

            entry_date = str(p.get("entry_date") or "").strip()
            try:
                parse_date_strict(entry_date)
            except ValueError as exc:
                raise LedgerError(str(exc)) from exc

            channel = self._clean_channel(p.get("channel"))
            channel_note = str(p.get("channel_note") or "").strip()[:100]
            note = str(p.get("note") or "").strip()[:500]

            existing = conn.execute(
                "SELECT * FROM entries WHERE id = ?;", (entry_id,)
            ).fetchone()
            seq = self.db.next_seq(conn)

            if existing is None:
                created_at = str(p.get("created_at") or ts)
                conn.execute(
                    """
                    INSERT INTO entries(
                        id, entry_type, amount_cents, category_id, entry_date,
                        channel, channel_note, note, source,
                        recurring_occurrence_key, deleted_at, created_at, updated_at, server_seq
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'manual', NULL, NULL, ?, ?, ?);
                    """,
                    (
                        entry_id,
                        entry_type,
                        amount_cents,
                        category_id,
                        entry_date,
                        channel,
                        channel_note,
                        note,
                        created_at,
                        ts,
                        seq,
                    ),
                )
            else:
                conn.execute(
                    """
                    UPDATE entries
                    SET entry_type = ?,
                        amount_cents = ?,
                        category_id = ?,
                        entry_date = ?,
                        channel = ?,
                        channel_note = ?,
                        note = ?,
                        deleted_at = NULL,
                        updated_at = ?,
                        server_seq = ?
                    WHERE id = ?;
                    """,
                    (
                        entry_type,
                        amount_cents,
                        category_id,
                        entry_date,
                        channel,
                        channel_note,
                        note,
                        ts,
                        seq,
                        entry_id,
                    ),
                )
            return entry_id, seq

        if op.op_type == "delete_entry":
            entry_id = str(p.get("id") or "").strip()
            if not entry_id:
                raise LedgerError("delete_entry 缺少 id")
            existing = conn.execute(
                "SELECT id FROM entries WHERE id = ?;", (entry_id,)
            ).fetchone()
            if existing is None:
                # 若服务端从未见过该流水（例如本地新建后未同步即删），幂等返回当前 seq
                return entry_id, self.db.current_seq(conn)
            seq = self.db.next_seq(conn)
            conn.execute(
                """
                UPDATE entries
                SET deleted_at = ?, updated_at = ?, server_seq = ?
                WHERE id = ?;
                """,
                (ts, ts, seq, entry_id),
            )
            return entry_id, seq

        if op.op_type == "restore_entry":
            entry_id = str(p.get("id") or "").strip()
            if not entry_id:
                raise LedgerError("restore_entry 缺少 id")
            existing = conn.execute(
                "SELECT id FROM entries WHERE id = ?;", (entry_id,)
            ).fetchone()
            if existing is None:
                raise LedgerError(f"无法恢复不存在的流水: {entry_id}", status_code=404)
            seq = self.db.next_seq(conn)
            conn.execute(
                """
                UPDATE entries
                SET deleted_at = NULL, updated_at = ?, server_seq = ?
                WHERE id = ?;
                """,
                (ts, seq, entry_id),
            )
            return entry_id, seq

        if op.op_type == "upsert_category":
            cat_id = str(p.get("id") or "").strip()
            if not cat_id:
                raise LedgerError("upsert_category 缺少 id")
            name = str(p.get("name") or "").strip()
            if not name or len(name) > 32:
                raise LedgerError("分类名称不能为空且不超过 32 个字符")
            is_archived = 1 if bool(p.get("is_archived", False)) else 0
            sort_order = int(p.get("sort_order", 100))

            existing = conn.execute(
                "SELECT * FROM categories WHERE id = ?;", (cat_id,)
            ).fetchone()
            seq = self.db.next_seq(conn)
            if existing is None:
                kind = str(p.get("kind") or "").strip()
                if kind not in CATEGORY_KINDS:
                    raise LedgerError(f"非法分类 kind: {kind!r}")
                conn.execute(
                    """
                    INSERT INTO categories(id, kind, name, sort_order, is_archived, updated_at, server_seq)
                    VALUES (?, ?, ?, ?, ?, ?, ?);
                    """,
                    (cat_id, kind, name, sort_order, is_archived, ts, seq),
                )
            else:
                if "kind" in p and p["kind"] != existing["kind"]:
                    raise LedgerError("不允许修改已有分类的收支归属类型")
                conn.execute(
                    """
                    UPDATE categories
                    SET name = ?, sort_order = ?, is_archived = ?, updated_at = ?, server_seq = ?
                    WHERE id = ?;
                    """,
                    (name, sort_order, is_archived, ts, seq, cat_id),
                )
            return cat_id, seq

        raise LedgerError(f"不支持的同步操作: {op.op_type!r}")

    def pull_changes(
        self, since_seq: int = 0, as_of_date: str | None = None
    ) -> SyncPullResponse:
        if since_seq < 0:
            raise LedgerError("since_seq 不能为负数")
        # 先把已到期的周期流水跑出来，确保手机拉取即看到最新周期入账
        self.run_due_recurring(as_of_date=as_of_date)

        with self.db.read_conn() as conn:
            seq = self.db.current_seq(conn)
            cat_rows = conn.execute(
                "SELECT * FROM categories WHERE server_seq > ? ORDER BY sort_order ASC, id ASC;",
                (since_seq,),
            ).fetchall()
            entry_rows = conn.execute(
                "SELECT * FROM entries WHERE server_seq > ? ORDER BY server_seq ASC;",
                (since_seq,),
            ).fetchall()
            tpl_rows = conn.execute(
                "SELECT * FROM recurring_templates WHERE server_seq > ? ORDER BY server_seq ASC;",
                (since_seq,),
            ).fetchall()
            occ_rows = conn.execute(
                "SELECT * FROM recurring_occurrences WHERE server_seq > ? ORDER BY server_seq ASC;",
                (since_seq,),
            ).fetchall()

        return SyncPullResponse(
            server_seq=seq,
            categories=[self._row_to_category(r) for r in cat_rows],
            entries=[self._row_to_entry(r) for r in entry_rows],
            recurring_templates=[self._row_to_template(r) for r in tpl_rows],
            recurring_occurrences=[self._row_to_occurrence(r) for r in occ_rows],
        )

    # ---------------- 月报汇总（含退款冲减） ----------------

    def get_monthly_summary(
        self, month: str, as_of_date: str | None = None
    ) -> MonthlySummaryOut:
        try:
            validate_month_strict(month)
        except ValueError as exc:
            raise LedgerError(str(exc)) from exc

        self.run_due_recurring(as_of_date=as_of_date)
        prefix = f"{month}-%"

        with self.db.read_conn() as conn:
            rows = conn.execute(
                """
                SELECT e.entry_type, e.amount_cents, e.category_id, c.name AS category_name
                FROM entries e
                JOIN categories c ON c.id = e.category_id
                WHERE e.deleted_at IS NULL AND e.entry_date LIKE ?;
                """,
                (prefix,),
            ).fetchall()

        income_cents = 0
        gross_expense_cents = 0
        refund_cents = 0
        exp_map: dict[str, dict[str, Any]] = {}
        inc_map: dict[str, dict[str, Any]] = {}

        for r in rows:
            etype = r["entry_type"]
            amt = int(r["amount_cents"])
            cid = r["category_id"]
            cname = r["category_name"]

            if etype == "income":
                income_cents += amt
                bucket = inc_map.setdefault(
                    cid,
                    {"category_id": cid, "category_name": cname, "amount_cents": 0},
                )
                bucket["amount_cents"] += amt
            elif etype == "expense":
                gross_expense_cents += amt
                bucket = exp_map.setdefault(
                    cid,
                    {
                        "category_id": cid,
                        "category_name": cname,
                        "expense_cents": 0,
                        "refund_cents": 0,
                    },
                )
                bucket["expense_cents"] += amt
            elif etype == "refund":
                refund_cents += amt
                bucket = exp_map.setdefault(
                    cid,
                    {
                        "category_id": cid,
                        "category_name": cname,
                        "expense_cents": 0,
                        "refund_cents": 0,
                    },
                )
                bucket["refund_cents"] += amt

        net_expense_cents = gross_expense_cents - refund_cents
        balance_cents = income_cents - net_expense_cents

        exp_list = [
            ExpenseCategorySummary(
                category_id=b["category_id"],
                category_name=b["category_name"],
                expense_cents=b["expense_cents"],
                refund_cents=b["refund_cents"],
                net_expense_cents=b["expense_cents"] - b["refund_cents"],
            )
            for b in exp_map.values()
        ]
        exp_list.sort(key=lambda x: (-x.net_expense_cents, x.category_id))

        inc_list = [
            IncomeCategorySummary(
                category_id=b["category_id"],
                category_name=b["category_name"],
                amount_cents=b["amount_cents"],
            )
            for b in inc_map.values()
        ]
        inc_list.sort(key=lambda x: (-x.amount_cents, x.category_id))

        return MonthlySummaryOut(
            month=month,
            income_cents=income_cents,
            gross_expense_cents=gross_expense_cents,
            refund_cents=refund_cents,
            net_expense_cents=net_expense_cents,
            balance_cents=balance_cents,
            entry_count=len(rows),
            expense_by_category=exp_list,
            income_by_category=inc_list,
        )

    # ---------------- 归澜 Agent 窄工具代记 ----------------

    def agent_add_entry(self, req: AgentAddEntryIn) -> AgentAddEntryOut:
        op_id = (req.op_id or "").strip() or f"agent_{uuid.uuid4()}"
        entry_date = req.entry_date or today_beijing_str()
        expected_kind = self._expected_category_kind(req.entry_type)
        fallback_cat_id = (
            DEFAULT_INCOME_OTHER_ID
            if expected_kind == "income"
            else DEFAULT_EXPENSE_OTHER_ID
        )

        with self.db.write_tx() as conn:
            dup = conn.execute(
                "SELECT response_json FROM processed_ops WHERE op_id = ?;", (op_id,)
            ).fetchone()
            if dup is not None:
                saved = json.loads(dup["response_json"])
                entry_row = conn.execute(
                    "SELECT * FROM entries WHERE id = ?;", (saved["entity_id"],)
                ).fetchone()
                cat_row = conn.execute(
                    "SELECT name FROM categories WHERE id = ?;",
                    (entry_row["category_id"],),
                ).fetchone()
                assert entry_row is not None and cat_row is not None
                return AgentAddEntryOut(
                    status="duplicate",
                    op_id=op_id,
                    entry=self._row_to_entry(entry_row),
                    category_name=cat_row["name"],
                )

            # 解析分类：优先 category_id，其次按名称匹配同收支类型的分类，缺省落「其他」
            resolved_cat: sqlite3.Row | None = None
            if req.category_id and req.category_id.strip():
                resolved_cat = self._validate_category_for_entry(
                    conn, req.category_id.strip(), req.entry_type
                )
            elif req.category_name and req.category_name.strip():
                cname = req.category_name.strip()
                resolved_cat = conn.execute(
                    "SELECT * FROM categories WHERE kind = ? AND name = ? ORDER BY is_archived ASC LIMIT 1;",
                    (expected_kind, cname),
                ).fetchone()
                if resolved_cat is None:
                    resolved_cat = conn.execute(
                        "SELECT * FROM categories WHERE id = ?;", (fallback_cat_id,)
                    ).fetchone()
            else:
                resolved_cat = conn.execute(
                    "SELECT * FROM categories WHERE id = ?;", (fallback_cat_id,)
                ).fetchone()

            assert resolved_cat is not None
            entry_id = str(uuid.uuid4())
            ts = now_iso()
            seq = self.db.next_seq(conn)
            conn.execute(
                """
                INSERT INTO entries(
                    id, entry_type, amount_cents, category_id, entry_date,
                    channel, channel_note, note, source,
                    recurring_occurrence_key, deleted_at, created_at, updated_at, server_seq
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'agent', NULL, NULL, ?, ?, ?);
                """,
                (
                    entry_id,
                    req.entry_type,
                    req.amount_cents,
                    resolved_cat["id"],
                    entry_date,
                    req.channel,
                    req.channel_note.strip(),
                    req.note.strip(),
                    ts,
                    ts,
                    seq,
                ),
            )
            conn.execute(
                """
                INSERT INTO processed_ops(op_id, actor, op_type, entity_id, response_json, created_at)
                VALUES (?, 'agent', 'agent_add_entry', ?, ?, ?);
                """,
                (
                    op_id,
                    entry_id,
                    json.dumps({"entity_id": entry_id, "server_seq": seq}),
                    ts,
                ),
            )
            entry_row = conn.execute(
                "SELECT * FROM entries WHERE id = ?;", (entry_id,)
            ).fetchone()
            assert entry_row is not None
            return AgentAddEntryOut(
                status="created",
                op_id=op_id,
                entry=self._row_to_entry(entry_row),
                category_name=resolved_cat["name"],
            )
