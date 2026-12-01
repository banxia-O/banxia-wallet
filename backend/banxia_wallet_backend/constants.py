"""前后端共享的全局固定常量种子（默认分类、合法枚举）。"""

from typing import Final

ENTRY_TYPES: Final[frozenset[str]] = frozenset({"expense", "income", "refund"})
RECURRING_ENTRY_TYPES: Final[frozenset[str]] = frozenset({"expense", "income"})
CATEGORY_KINDS: Final[frozenset[str]] = frozenset({"expense", "income"})
CHANNELS: Final[frozenset[str]] = frozenset({"alipay", "wechat", "bank"})
ENTRY_SOURCES: Final[frozenset[str]] = frozenset({"manual", "agent", "recurring"})
TEMPLATE_STATUSES: Final[frozenset[str]] = frozenset({"active", "paused", "ended"})
FREQUENCY_UNITS: Final[frozenset[str]] = frozenset({"day", "week", "month"})

DEFAULT_EXPENSE_OTHER_ID: Final[str] = "exp_other"
DEFAULT_INCOME_OTHER_ID: Final[str] = "inc_other"

# 全局固定默认分类种子：(id, kind, name, sort_order)
DEFAULT_CATEGORIES: Final[tuple[tuple[str, str, str, int], ...]] = (
    # 支出默认分类
    ("exp_food", "expense", "餐饮", 10),
    ("exp_transport", "expense", "交通", 20),
    ("exp_housing", "expense", "住宿水电", 30),
    ("exp_daily", "expense", "日用", 40),
    ("exp_medical", "expense", "医疗", 50),
    ("exp_study", "expense", "学习资料", 60),
    ("exp_exam", "expense", "课程考试", 70),
    ("exp_software", "expense", "软件订阅", 80),
    ("exp_other", "expense", "其他", 90),
    # 收入默认分类
    ("inc_salary", "income", "工资/补助", 110),
    ("inc_scholarship", "income", "奖学金", 120),
    ("inc_bonus", "income", "奖金", 130),
    ("inc_labor", "income", "劳务", 140),
    ("inc_interest", "income", "利息", 150),
    ("inc_other", "income", "其他", 160),
)
