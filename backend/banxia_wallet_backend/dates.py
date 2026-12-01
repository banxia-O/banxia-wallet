"""北京时间（UTC+8）日期与周期锚定日计算工具。

不依赖系统 tzdata，直接使用固定偏移 UTC+08:00（北京时间无夏令时），
账务日期全程使用 'YYYY-MM-DD' 纯字符串，避免跨时区换算漂移。
"""

from __future__ import annotations

import calendar
import re
from datetime import date, datetime, timedelta, timezone

BEIJING_TZ = timezone(timedelta(hours=8), name="Asia/Shanghai")

_DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
_MONTH_RE = re.compile(r"^\d{4}-\d{2}$")


def now_beijing() -> datetime:
    return datetime.now(BEIJING_TZ)


def now_iso() -> str:
    return now_beijing().isoformat(timespec="seconds")


def today_beijing_str() -> str:
    return now_beijing().date().isoformat()


def current_month_beijing_str() -> str:
    return today_beijing_str()[:7]


def parse_date_strict(value: str) -> date:
    if not isinstance(value, str) or not _DATE_RE.match(value):
        raise ValueError(f"日期格式必须为 YYYY-MM-DD，收到: {value!r}")
    return date.fromisoformat(value)


def validate_month_strict(value: str) -> str:
    if not isinstance(value, str) or not _MONTH_RE.match(value):
        raise ValueError(f"月份格式必须为 YYYY-MM，收到: {value!r}")
    year, month = int(value[:4]), int(value[5:7])
    if not (1970 <= year <= 2100 and 1 <= month <= 12):
        raise ValueError(f"非法月份: {value!r}")
    return value


def compute_scheduled_date(year: int, month: int, anchor_day: int) -> date:
    """按锚定日计算某年某月的实际入账日。

    若当月缺少对应日（如 2 月无 31 日），落到当月最后一天；
    后续月份有对应日时自动回到原定 anchor_day。
    """
    if not (1 <= anchor_day <= 31):
        raise ValueError(f"anchor_day 必须在 1~31 之间，收到: {anchor_day}")
    last_day = calendar.monthrange(year, month)[1]
    return date(year, month, min(anchor_day, last_day))


def advance_months_anchored(current: date, interval_months: int, anchor_day: int) -> date:
    """从当前计划日期向后推进 interval_months 个月，并按 anchor_day 锚定。"""
    if interval_months < 1:
        raise ValueError(f"interval_months 必须 >= 1，收到: {interval_months}")
    total_months = (current.year * 12 + (current.month - 1)) + interval_months
    target_year, target_month_zero = divmod(total_months, 12)
    return compute_scheduled_date(target_year, target_month_zero + 1, anchor_day)


def advance_schedule(
    current: date,
    frequency_unit: str,
    interval_count: int,
    anchor_day: int,
) -> date:
    """按周期单位（day / week / month）与步长推进到下一计划日期。"""
    if interval_count < 1:
        raise ValueError(f"interval_count 必须 >= 1，收到: {interval_count}")
    if frequency_unit == "day":
        return current + timedelta(days=interval_count)
    if frequency_unit == "week":
        return current + timedelta(days=7 * interval_count)
    if frequency_unit == "month":
        return advance_months_anchored(current, interval_count, anchor_day)
    raise ValueError(f"不支持的周期单位: {frequency_unit!r}")
