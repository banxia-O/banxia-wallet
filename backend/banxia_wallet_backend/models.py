"""Pydantic v2 请求与响应数据契约。"""

from __future__ import annotations

from typing import Any, Literal
from pydantic import BaseModel, Field, field_validator

from .constants import CHANNELS
from .dates import parse_date_strict, validate_month_strict

MAX_CENTS = 100_000_000_00  # 10 亿元人民币上限保护

EntryType = Literal["expense", "income", "refund"]
RecurringEntryType = Literal["expense", "income"]
CategoryKind = Literal["expense", "income"]
ChannelType = Literal["alipay", "wechat", "bank"]
EntrySource = Literal["manual", "agent", "recurring"]
TemplateStatus = Literal["active", "paused", "ended"]
FrequencyUnit = Literal["day", "week", "month"]
SyncOpType = Literal[
    "upsert_entry",
    "delete_entry",
    "restore_entry",
    "upsert_category",
]


def _normalize_channel(v: str | None) -> str | None:
    if v is None:
        return None
    cleaned = v.strip()
    if not cleaned:
        return None
    if cleaned not in CHANNELS:
        raise ValueError(f"不支持的支付/收款渠道: {cleaned!r}")
    return cleaned


class CategoryOut(BaseModel):
    id: str
    kind: CategoryKind
    name: str
    sort_order: int
    is_archived: bool
    updated_at: str
    server_seq: int


class EntryOut(BaseModel):
    id: str
    entry_type: EntryType
    amount_cents: int
    category_id: str
    entry_date: str
    channel: ChannelType | None = None
    channel_note: str = ""
    note: str = ""
    source: EntrySource
    recurring_occurrence_key: str | None = None
    deleted_at: str | None = None
    created_at: str
    updated_at: str
    server_seq: int


class RecurringTemplateOut(BaseModel):
    id: str
    entry_type: RecurringEntryType
    amount_cents: int
    category_id: str
    start_date: str
    frequency_unit: FrequencyUnit = "month"
    interval_count: int = 1
    anchor_day: int
    interval_months: int
    next_run_date: str
    channel: ChannelType | None = None
    channel_note: str = ""
    note: str = ""
    status: TemplateStatus
    created_at: str
    updated_at: str
    server_seq: int


class RecurringOccurrenceOut(BaseModel):
    occurrence_key: str
    template_id: str
    scheduled_date: str
    resolution: Literal["generated", "manual_linked"]
    entry_id: str
    created_at: str
    server_seq: int


# ---------- 同步 Push / Pull ----------


class SyncOperationIn(BaseModel):
    op_id: str = Field(..., min_length=1, max_length=128)
    op_type: SyncOpType
    payload: dict[str, Any]


class SyncPushRequest(BaseModel):
    operations: list[SyncOperationIn] = Field(default_factory=list, max_length=500)


class SyncOpResult(BaseModel):
    op_id: str
    status: Literal["applied", "duplicate"]
    entity_id: str
    server_seq: int


class SyncPushResponse(BaseModel):
    server_seq: int
    results: list[SyncOpResult]


class SyncPullResponse(BaseModel):
    server_seq: int
    categories: list[CategoryOut]
    entries: list[EntryOut]
    recurring_templates: list[RecurringTemplateOut]
    recurring_occurrences: list[RecurringOccurrenceOut]


# ---------- 月度报表 ----------


class ExpenseCategorySummary(BaseModel):
    category_id: str
    category_name: str
    expense_cents: int
    refund_cents: int
    net_expense_cents: int


class IncomeCategorySummary(BaseModel):
    category_id: str
    category_name: str
    amount_cents: int


class MonthlySummaryOut(BaseModel):
    month: str
    income_cents: int
    gross_expense_cents: int
    refund_cents: int
    net_expense_cents: int
    balance_cents: int
    entry_count: int
    expense_by_category: list[ExpenseCategorySummary]
    income_by_category: list[IncomeCategorySummary]


# ---------- 周期记账接口 ----------


class RecurringCreateIn(BaseModel):
    id: str | None = Field(default=None, max_length=64)
    entry_type: RecurringEntryType
    amount_cents: int = Field(..., gt=0, le=MAX_CENTS)
    category_id: str = Field(..., min_length=1, max_length=64)
    start_date: str
    frequency_unit: FrequencyUnit = "month"
    interval_count: int | None = Field(default=None, ge=1, le=365)
    anchor_day: int | None = Field(default=None, ge=1, le=31)
    interval_months: int = Field(default=1, ge=1, le=60)
    channel: str | None = None
    channel_note: str = Field(default="", max_length=100)
    note: str = Field(default="", max_length=500)

    @field_validator("start_date")
    @classmethod
    def _check_start_date(cls, v: str) -> str:
        parse_date_strict(v)
        return v

    @field_validator("channel")
    @classmethod
    def _check_channel(cls, v: str | None) -> str | None:
        return _normalize_channel(v)


class RecurringUpdateIn(BaseModel):
    amount_cents: int | None = Field(default=None, gt=0, le=MAX_CENTS)
    category_id: str | None = Field(default=None, min_length=1, max_length=64)
    frequency_unit: FrequencyUnit | None = None
    interval_count: int | None = Field(default=None, ge=1, le=365)
    anchor_day: int | None = Field(default=None, ge=1, le=31)
    interval_months: int | None = Field(default=None, ge=1, le=60)
    next_run_date: str | None = None
    channel: str | None = "__UNSET__"
    channel_note: str | None = Field(default=None, max_length=100)
    note: str | None = Field(default=None, max_length=500)
    status: TemplateStatus | None = None

    @field_validator("next_run_date")
    @classmethod
    def _check_next_date(cls, v: str | None) -> str | None:
        if v is not None:
            parse_date_strict(v)
        return v


class RecurringLinkManualIn(BaseModel):
    entry_id: str = Field(..., min_length=1, max_length=64)
    scheduled_date: str | None = None

    @field_validator("scheduled_date")
    @classmethod
    def _check_sched_date(cls, v: str | None) -> str | None:
        if v is not None:
            parse_date_strict(v)
        return v


# ---------- 归澜 Agent 窄权限接口 ----------


class AgentAddEntryIn(BaseModel):
    op_id: str | None = Field(default=None, min_length=1, max_length=128)
    entry_type: EntryType
    amount_cents: int = Field(..., gt=0, le=MAX_CENTS)
    category_id: str | None = Field(default=None, max_length=64)
    category_name: str | None = Field(default=None, max_length=64)
    entry_date: str | None = None
    channel: str | None = None
    channel_note: str = Field(default="", max_length=100)
    note: str = Field(default="", max_length=500)

    @field_validator("entry_date")
    @classmethod
    def _check_entry_date(cls, v: str | None) -> str | None:
        if v is not None:
            parse_date_strict(v)
        return v

    @field_validator("channel")
    @classmethod
    def _check_agent_channel(cls, v: str | None) -> str | None:
        return _normalize_channel(v)


class AgentAddEntryOut(BaseModel):
    status: Literal["created", "duplicate"]
    op_id: str
    entry: EntryOut
    category_name: str
