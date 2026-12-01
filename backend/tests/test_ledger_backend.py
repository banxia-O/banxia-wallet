"""半夏钱包后端全链路验收测试套件（对齐 PRD 第 6 节与全部边界补丁）。"""

from __future__ import annotations

from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from banxia_wallet_backend.app import create_app
from banxia_wallet_backend.config import Settings
from banxia_wallet_backend.models import (
    RecurringCreateIn,
    RecurringLinkManualIn,
    RecurringUpdateIn,
    SyncOperationIn,
)
from banxia_wallet_backend.service import LedgerService

APP_TOKEN = "test-app-secret-token-123456"
AGENT_TOKEN = "test-agent-secret-token-789012"


@pytest.fixture()
def app_env(tmp_path: Path):
    cfg = Settings(
        db_path=tmp_path / "test_wallet.db",
        app_token=APP_TOKEN,
        agent_token=AGENT_TOKEN,
        agent_allowed_hosts=frozenset({"127.0.0.1", "::1", "localhost", "testclient"}),
        recurring_interval_sec=0,  # 测试中手动精确控制时钟推进
    )
    app = create_app(cfg)
    with TestClient(app) as client:
        yield client, app.state.service


def _app_headers() -> dict[str, str]:
    return {"Authorization": f"Bearer {APP_TOKEN}"}


def _agent_headers() -> dict[str, str]:
    return {"Authorization": f"Bearer {AGENT_TOKEN}"}


def test_idempotent_push_blank_channel_and_category_rename(app_env):
    """验收 1：渠道与备注留空、断网重传两次只落一笔、分类改名保持历史归属、删除与瞬时撤销。"""
    client, _ = app_env

    # 初始拉取应包含 15 个固定常量默认分类
    pull0 = client.get("/api/v1/sync/pull?since_seq=0", headers=_app_headers())
    assert pull0.status_code == 200
    data0 = pull0.json()
    assert len(data0["categories"]) == 15
    seq0 = data0["server_seq"]

    # 模拟手机离线记一笔（渠道、备注均留空），联网重传两次同一 op_id
    op_payload = {
        "operations": [
            {
                "op_id": "op_offline_001",
                "op_type": "upsert_entry",
                "payload": {
                    "id": "entry_001",
                    "entry_type": "expense",
                    "amount_cents": 2550,
                    "category_id": "exp_food",
                    "entry_date": "2026-12-01",
                    "channel": None,
                    "channel_note": "",
                    "note": "",
                },
            }
        ]
    }
    r1 = client.post("/api/v1/sync/push", json=op_payload, headers=_app_headers())
    assert r1.status_code == 200
    assert r1.json()["results"][0]["status"] == "applied"

    r2 = client.post("/api/v1/sync/push", json=op_payload, headers=_app_headers())
    assert r2.status_code == 200
    assert r2.json()["results"][0]["status"] == "duplicate"

    # 改名默认分类 exp_food：「餐饮」 -> 「伙食饮品」
    rename_resp = client.post(
        "/api/v1/sync/push",
        json={
            "operations": [
                {
                    "op_id": "op_rename_cat_1",
                    "op_type": "upsert_category",
                    "payload": {
                        "id": "exp_food",
                        "name": "伙食饮品",
                        "sort_order": 10,
                        "is_archived": False,
                    },
                }
            ]
        },
        headers=_app_headers(),
    )
    assert rename_resp.status_code == 200

    # 月报中旧账自动归在改名后的「伙食饮品」下，且只算了一笔 2550 分
    summary = client.get(
        "/api/v1/summary?month=2026-12", headers=_app_headers()
    ).json()
    assert summary["net_expense_cents"] == 2550
    assert summary["entry_count"] == 1
    assert summary["expense_by_category"][0]["category_id"] == "exp_food"
    assert summary["expense_by_category"][0]["category_name"] == "伙食饮品"

    # 删除流水 + 5 秒内撤销恢复（restore_entry）
    del_resp = client.post(
        "/api/v1/sync/push",
        json={
            "operations": [
                {
                    "op_id": "op_del_001",
                    "op_type": "delete_entry",
                    "payload": {"id": "entry_001"},
                }
            ]
        },
        headers=_app_headers(),
    )
    assert del_resp.status_code == 200
    assert (
        client.get("/api/v1/summary?month=2026-12", headers=_app_headers()).json()[
            "entry_count"
        ]
        == 0
    )

    undo_resp = client.post(
        "/api/v1/sync/push",
        json={
            "operations": [
                {
                    "op_id": "op_undo_001",
                    "op_type": "restore_entry",
                    "payload": {"id": "entry_001"},
                }
            ]
        },
        headers=_app_headers(),
    )
    assert undo_resp.status_code == 200
    pull_inc = client.get(
        f"/api/v1/sync/pull?since_seq={seq0}", headers=_app_headers()
    ).json()
    assert len(pull_inc["entries"]) == 1
    assert pull_inc["entries"][0]["deleted_at"] is None


def test_monthly_summary_and_cross_month_refund(app_env):
    """验收 2：合成账核对月报与跨月退款冲减（退款不算新收入，跨月净支出可为负）。"""
    client, _ = app_env

    ops = [
        # 11 月：工资补助 3000 元，日用买大衣 500 元，餐饮 200 元
        {
            "op_id": "m1",
            "op_type": "upsert_entry",
            "payload": {
                "id": "e_nov_sal",
                "entry_type": "income",
                "amount_cents": 300000,
                "category_id": "inc_salary",
                "entry_date": "2026-11-10",
                "channel": "bank",
            },
        },
        {
            "op_id": "m2",
            "op_type": "upsert_entry",
            "payload": {
                "id": "e_nov_coat",
                "entry_type": "expense",
                "amount_cents": 50000,
                "category_id": "exp_daily",
                "entry_date": "2026-11-28",
                "channel": "alipay",
            },
        },
        {
            "op_id": "m3",
            "op_type": "upsert_entry",
            "payload": {
                "id": "e_nov_food",
                "entry_type": "expense",
                "amount_cents": 20000,
                "category_id": "exp_food",
                "entry_date": "2026-11-29",
                "channel": "wechat",
            },
        },
        # 12 月：退掉 11 月的大衣退款 500 元（当月日用无新消费），另餐饮 150 元，安全垫利息 12.50 元
        {
            "op_id": "m4",
            "op_type": "upsert_entry",
            "payload": {
                "id": "e_dec_refund",
                "entry_type": "refund",
                "amount_cents": 50000,
                "category_id": "exp_daily",
                "entry_date": "2026-12-03",
                "channel": "alipay",
                "note": "退 11 月大衣",
            },
        },
        {
            "op_id": "m5",
            "op_type": "upsert_entry",
            "payload": {
                "id": "e_dec_food",
                "entry_type": "expense",
                "amount_cents": 15000,
                "category_id": "exp_food",
                "entry_date": "2026-12-04",
            },
        },
        {
            "op_id": "m6",
            "op_type": "upsert_entry",
            "payload": {
                "id": "e_dec_int",
                "entry_type": "income",
                "amount_cents": 1250,
                "category_id": "inc_interest",
                "entry_date": "2026-12-05",
            },
        },
    ]
    res = client.post(
        "/api/v1/sync/push", json={"operations": ops}, headers=_app_headers()
    )
    assert res.status_code == 200

    nov = client.get("/api/v1/summary?month=2026-11", headers=_app_headers()).json()
    assert nov["income_cents"] == 300000
    assert nov["net_expense_cents"] == 70000
    assert nov["balance_cents"] == 230000

    dec = client.get("/api/v1/summary?month=2026-12", headers=_app_headers()).json()
    assert dec["income_cents"] == 1250  # 退款绝不计入收入
    assert dec["gross_expense_cents"] == 15000
    assert dec["refund_cents"] == 50000
    assert dec["net_expense_cents"] == -35000  # 150 - 500 = -350 元
    assert dec["balance_cents"] == 36250  # 12.50 - (-350) = +362.50 元

    daily_cat = next(
        c for c in dec["expense_by_category"] if c["category_id"] == "exp_daily"
    )
    assert daily_cat["net_expense_cents"] == -50000

    # 校验：退款不允许绑定收入分类
    bad = client.post(
        "/api/v1/sync/push",
        json={
            "operations": [
                {
                    "op_id": "bad_refund",
                    "op_type": "upsert_entry",
                    "payload": {
                        "id": "e_bad",
                        "entry_type": "refund",
                        "amount_cents": 100,
                        "category_id": "inc_salary",
                        "entry_date": "2026-12-05",
                    },
                }
            ]
        },
        headers=_app_headers(),
    )
    assert bad.status_code == 400


def test_recurring_engine_month_end_anchor_pause_and_manual_link(app_env):
    """验收 3：测试时钟跑每月10号、每3个月、月末31号回弹、暂停不补账、提前与事后关联已手记不重账。"""
    _, service = app_env
    assert isinstance(service, LedgerService)

    # 1. 月末 31 号按月模板：2026-01-31 -> 2026-02-28 -> 2026-03-31
    tpl_end = service.create_recurring_template(
        RecurringCreateIn(
            entry_type="expense",
            amount_cents=1800,
            category_id="exp_software",
            start_date="2026-01-31",
            interval_months=1,
            note="云存储月付",
        ),
        as_of_date="2026-01-01",
    )
    assert tpl_end.anchor_day == 31
    assert tpl_end.next_run_date == "2026-01-31"

    gen1 = service.run_due_recurring(as_of_date="2026-03-31")
    assert [e.entry_date for e in gen1] == [
        "2026-01-31",
        "2026-02-28",
        "2026-03-31",
    ]
    # 相同日期重复跑，0 新增
    assert service.run_due_recurring(as_of_date="2026-03-31") == []

    # 2. 每 3 个月房租 + 暂停与恢复
    tpl_rent = service.create_recurring_template(
        RecurringCreateIn(
            entry_type="expense",
            amount_cents=450000,
            category_id="exp_housing",
            start_date="2026-01-10",
            interval_months=3,
            note="季度房租",
        ),
        as_of_date="2026-01-10",
    )
    assert tpl_rent.next_run_date == "2026-04-10"
    # 暂停模板度过 4 月与 7 月，9 月恢复时不应补跑暂停期的 4 月与 7 月，下次应落在 10 月 10 日
    service.update_recurring_template(
        tpl_rent.id, RecurringUpdateIn(status="paused"), as_of_date="2026-03-01"
    )
    aug_generated = service.run_due_recurring(as_of_date="2026-08-01")
    assert [e for e in aug_generated if e.category_id == "exp_housing"] == []
    resumed = service.update_recurring_template(
        tpl_rent.id, RecurringUpdateIn(status="active"), as_of_date="2026-09-01"
    )
    assert resumed.next_run_date == "2026-10-10"

    # 3. 每月 10 号补助：测试「提前手记关联」与「自动生成后事后手记替换」
    tpl_sal = service.create_recurring_template(
        RecurringCreateIn(
            entry_type="income",
            amount_cents=80000,
            category_id="inc_salary",
            start_date="2026-10-10",
            interval_months=1,
            note="研究生月度补助",
        ),
        as_of_date="2026-10-01",
    )
    # 10 月 8 日提前手记了 10 月补助，并标记 2026-10-10 期为已手记
    service.push_operations(
        [
            SyncOperationIn(
                op_id="op_early_sal",
                op_type="upsert_entry",
                payload={
                    "id": "manual_oct_sal",
                    "entry_type": "income",
                    "amount_cents": 80000,
                    "category_id": "inc_salary",
                    "entry_date": "2026-10-08",
                },
            )
        ]
    )
    updated_tpl, occ = service.link_manual_occurrence(
        tpl_sal.id,
        RecurringLinkManualIn(entry_id="manual_oct_sal", scheduled_date="2026-10-10"),
    )
    assert occ.resolution == "manual_linked"
    assert updated_tpl.next_run_date == "2026-11-10"
    # 到了 10 月 10 日跑定时器，不会重复生成 10 月补助
    oct_due = service.run_due_recurring(as_of_date="2026-10-15")
    assert [e.id for e in oct_due if e.category_id == "inc_salary"] == []

    # 到了 11 月 10 日，定时器已先自动生成了 11 月补助；用户随后把自己的手记账关联到 2026-11-10
    nov_due = service.run_due_recurring(as_of_date="2026-11-10")
    auto_nov = next(e for e in nov_due if e.category_id == "inc_salary")
    service.push_operations(
        [
            SyncOperationIn(
                op_id="op_late_sal",
                op_type="upsert_entry",
                payload={
                    "id": "manual_nov_sal",
                    "entry_type": "income",
                    "amount_cents": 82000,
                    "category_id": "inc_salary",
                    "entry_date": "2026-11-10",
                },
            )
        ]
    )
    service.link_manual_occurrence(
        tpl_sal.id,
        RecurringLinkManualIn(entry_id="manual_nov_sal", scheduled_date="2026-11-10"),
    )
    # 核验 11 月总收入只有手记的 820 元，自动生成的那笔 800 元已被原子软删！
    nov_sum = service.get_monthly_summary("2026-11", as_of_date="2026-11-10")
    assert nov_sum["income_cents"] == 82000 if isinstance(nov_sum, dict) else nov_sum.income_cents == 82000
    pulled = service.pull_changes(since_seq=0, as_of_date="2026-11-10")
    deleted_auto = next(e for e in pulled.entries if e.id == auto_nov.id)
    assert deleted_auto.deleted_at is not None


def test_agent_endpoints_and_strict_permission_isolation(app_env):
    """验收 4：归澜 Agent 查汇总与幂等代记、App 增量可见、越权与反代穿透全部拦截。"""
    client, _ = app_env

    # Agent 代记：「帮我记一笔，买书 30」，指定分类名「学习资料」，重试两次只落一笔
    agent_req = {
        "op_id": "agent_book_001",
        "entry_type": "expense",
        "amount_cents": 3000,
        "category_name": "学习资料",
        "entry_date": "2026-12-01",
        "note": "买专业书",
    }
    r1 = client.post("/agent/v1/entries", json=agent_req, headers=_agent_headers())
    assert r1.status_code == 200
    assert r1.json()["status"] == "created"
    assert r1.json()["entry"]["category_id"] == "exp_study"
    assert r1.json()["entry"]["source"] == "agent"

    r2 = client.post("/agent/v1/entries", json=agent_req, headers=_agent_headers())
    assert r2.status_code == 200
    assert r2.json()["status"] == "duplicate"

    # Agent 代记缺省分类时，自动落「其他」(exp_other)
    r3 = client.post(
        "/agent/v1/entries",
        json={
            "op_id": "agent_misc_002",
            "entry_type": "expense",
            "amount_cents": 1200,
            "entry_date": "2026-12-01",
        },
        headers=_agent_headers(),
    )
    assert r3.status_code == 200
    assert r3.json()["entry"]["category_id"] == "exp_other"

    # Agent 查询月度汇总
    sum_resp = client.get(
        "/agent/v1/summary?month=2026-12", headers=_agent_headers()
    )
    assert sum_resp.status_code == 200
    assert sum_resp.json()["net_expense_cents"] == 4200

    # App 联网拉增量能看到这两笔 source='agent' 的记录
    pull = client.get("/api/v1/sync/pull?since_seq=0", headers=_app_headers()).json()
    agent_entries = [e for e in pull["entries"] if e["source"] == "agent"]
    assert len(agent_entries) == 2

    # 权限边界核验：
    # 1) 无凭据访问均拒绝
    assert client.get("/api/v1/sync/pull").status_code == 401
    assert client.get("/agent/v1/summary").status_code == 401

    # 2) 拿 Agent Token 请求删账、同步拉取或改周期模板均返回 403
    assert client.get("/api/v1/sync/pull", headers=_agent_headers()).status_code == 403
    assert (
        client.post(
            "/api/v1/sync/push",
            json={"operations": []},
            headers=_agent_headers(),
        ).status_code
        == 403
    )
    assert (
        client.post(
            "/api/v1/recurring",
            json={
                "entry_type": "expense",
                "amount_cents": 1000,
                "category_id": "exp_other",
                "start_date": "2026-12-10",
            },
            headers=_agent_headers(),
        ).status_code
        == 403
    )

    # 3) 模拟公网反代附带 X-Forwarded-For 请求 /agent/*，即使有 Agent Token 也返回 403
    proxied = client.get(
        "/agent/v1/summary",
        headers={**_agent_headers(), "X-Forwarded-For": "203.0.113.5"},
    )
    assert proxied.status_code == 403


def test_daily_weekly_recurring_and_legacy_schema_migration(app_env, tmp_path: Path):
    """验证每日、每周（基金定投场景）、暂停恢复及旧版数据库平滑迁移。"""
    import sqlite3
    from banxia_wallet_backend.db import Database

    _, service = app_env
    assert isinstance(service, LedgerService)

    # 1. 每周四基金定投 300 元（2026-12-03 起，每 1 周）
    tpl_fund = service.create_recurring_template(
        RecurringCreateIn(
            entry_type="expense",
            amount_cents=30000,
            category_id="exp_other",
            start_date="2026-12-03",
            frequency_unit="week",
            interval_count=1,
            channel="alipay",
            note="每周基金定投",
        ),
        as_of_date="2026-12-01",
    )
    assert tpl_fund.frequency_unit == "week"
    assert tpl_fund.interval_count == 1
    assert tpl_fund.next_run_date == "2026-12-03"

    gen_weeks = service.run_due_recurring(as_of_date="2026-12-25")
    assert [e.entry_date for e in gen_weeks] == [
        "2026-12-03",
        "2026-12-10",
        "2026-12-17",
        "2026-12-24",
    ]

    # 2. 每日记账模板 + 暂停恢复跳过暂停期
    tpl_daily = service.create_recurring_template(
        RecurringCreateIn(
            entry_type="expense",
            amount_cents=800,
            category_id="exp_food",
            start_date="2026-12-01",
            frequency_unit="day",
            interval_count=1,
            note="每日豆浆早餐",
        ),
        as_of_date="2026-12-03",
    )
    assert tpl_daily.next_run_date == "2026-12-04"
    service.update_recurring_template(
        tpl_daily.id, RecurringUpdateIn(status="paused"), as_of_date="2026-12-03"
    )
    resumed_daily = service.update_recurring_template(
        tpl_daily.id, RecurringUpdateIn(status="active"), as_of_date="2026-12-10"
    )
    # 12-04 ~ 12-09 暂停期不补账，12-10 恢复当天生成 12-10 并推进到 12-11
    assert resumed_daily.next_run_date == "2026-12-11"

    # 3. 模拟旧版无 frequency_unit 列的 SQLite 库，验证 init_schema 自动平滑迁移
    old_db_path = tmp_path / "legacy_v1.db"
    conn = sqlite3.connect(str(old_db_path))
    conn.executescript(
        """
        CREATE TABLE categories (
            id TEXT PRIMARY KEY, kind TEXT NOT NULL, name TEXT NOT NULL,
            sort_order INTEGER NOT NULL, is_archived INTEGER NOT NULL DEFAULT 0,
            updated_at TEXT NOT NULL, server_seq INTEGER NOT NULL
        );
        INSERT INTO categories VALUES ('exp_housing', 'expense', '住宿水电', 30, 0, '2026-12-01', 1);
        CREATE TABLE recurring_templates (
            id TEXT PRIMARY KEY, entry_type TEXT NOT NULL, amount_cents INTEGER NOT NULL,
            category_id TEXT NOT NULL, start_date TEXT NOT NULL, anchor_day INTEGER NOT NULL,
            interval_months INTEGER NOT NULL, next_run_date TEXT NOT NULL,
            channel TEXT, channel_note TEXT NOT NULL DEFAULT '', note TEXT NOT NULL DEFAULT '',
            status TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
            server_seq INTEGER NOT NULL
        );
        INSERT INTO recurring_templates VALUES (
            'tpl_old_1', 'expense', 450000, 'exp_housing', '2026-01-10', 10, 3,
            '2027-01-10', NULL, '', '房租', 'active', '2026-12-01', '2026-12-01', 2
        );
        """
    )
    conn.close()

    migrated_db = Database(old_db_path)
    migrated_svc = LedgerService(migrated_db)
    tpls = migrated_svc.list_recurring_templates()
    assert len(tpls) == 1
    assert tpls[0].frequency_unit == "month"
    assert tpls[0].interval_count == 3
