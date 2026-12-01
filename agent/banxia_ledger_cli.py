#!/usr/bin/env python3
"""半夏钱包归澜本机窄工具 CLI（零第三方依赖，仅用 Python 标准库）。

提供两个子命令：
  1. ledger_get_summary -> summary [--month YYYY-MM]
  2. ledger_add_entry   -> add --type expense|income|refund --yuan 30.00 [--category 学习资料] ...
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP


def _yuan_to_cents(yuan_str: str) -> int:
    try:
        dec = Decimal(yuan_str.strip())
    except InvalidOperation as exc:
        raise SystemExit(f"错误：金额格式非法 ({yuan_str!r})，请输入数字金额，如 30 或 12.50") from exc
    if dec <= 0:
        raise SystemExit("错误：金额必须大于 0（退款请选择 --type refund 并填正数金额）")
    # 检查最多两位小数
    scaled = dec * Decimal("100")
    if scaled != scaled.to_integral_value(rounding=ROUND_HALF_UP):
        raise SystemExit(f"错误：人民币金额最多精确到分（两位小数），收到: {yuan_str!r}")
    return int(scaled)


def _format_yuan(cents: int) -> str:
    sign = "-" if cents < 0 else ""
    abs_val = abs(cents)
    return f"{sign}¥{abs_val // 100}.{abs_val % 100:02d}"


def _call_local_api(
    method: str, path: str, token: str, base_url: str, payload: dict | None = None
) -> dict:
    url = f"{base_url.rstrip('/')}{path}"
    headers = {
        "Authorization": f"Bearer {token}",
        "Accept": "application/json",
    }
    data_bytes = None
    if payload is not None:
        data_bytes = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        headers["Content-Type"] = "application/json; charset=utf-8"

    req = urllib.request.Request(url, data=data_bytes, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as exc:
        body = exc.read().decode("utf-8", errors="replace")
        try:
            detail = json.loads(body).get("detail", body)
        except Exception:
            detail = body
        raise SystemExit(f"账本接口请求失败 (HTTP {exc.code}): {detail}") from exc
    except urllib.error.URLError as exc:
        raise SystemExit(f"无法连接本机半夏钱包后端 ({url}): {exc.reason}") from exc


def cmd_summary(args: argparse.Namespace, token: str, base_url: str) -> None:
    query = (
        f"?month={urllib.parse.quote(args.month)}"
        if args.month
        else ""
    )
    data = _call_local_api("GET", f"/agent/v1/summary{query}", token, base_url)
    if args.json:
        print(json.dumps(data, ensure_ascii=False, indent=2))
        return

    print(f"【半夏钱包 · {data['month']} 月度汇总】")
    print(f"- 已记录收入：{_format_yuan(data['income_cents'])}")
    print(
        f"- 生活支出净额：{_format_yuan(data['net_expense_cents'])}"
        f"（消费 {_format_yuan(data['gross_expense_cents'])}，退款冲减 {_format_yuan(data['refund_cents'])}）"
    )
    print(f"- 生活结余：{_format_yuan(data['balance_cents'])}（共 {data['entry_count']} 笔流水）")
    if data["expense_by_category"]:
        print("- 支出分类明细：")
        for c in data["expense_by_category"]:
            print(f"  · {c['category_name']}：{_format_yuan(c['net_expense_cents'])}")
    if data["income_by_category"]:
        print("- 收入分类明细：")
        for c in data["income_by_category"]:
            print(f"  · {c['category_name']}：{_format_yuan(c['amount_cents'])}")


def cmd_add(args: argparse.Namespace, token: str, base_url: str) -> None:
    amount_cents = _yuan_to_cents(args.yuan)
    payload: dict = {
        "entry_type": args.type,
        "amount_cents": amount_cents,
    }
    if args.op_id:
        payload["op_id"] = args.op_id
    if args.category:
        payload["category_name"] = args.category
    if args.category_id:
        payload["category_id"] = args.category_id
    if args.date:
        payload["entry_date"] = args.date
    if args.channel:
        payload["channel"] = args.channel
    if args.channel_note:
        payload["channel_note"] = args.channel_note
    if args.note:
        payload["note"] = args.note

    data = _call_local_api("POST", "/agent/v1/entries", token, base_url, payload)
    if args.json:
        print(json.dumps(data, ensure_ascii=False, indent=2))
        return

    entry = data["entry"]
    type_label = {"expense": "支出", "income": "收入", "refund": "退款"}[entry["entry_type"]]
    dup_hint = "（幂等去重，未重复写入）" if data["status"] == "duplicate" else ""
    print(
        f"已记入半夏钱包{dup_hint}：{type_label} {_format_yuan(entry['amount_cents'])}｜"
        f"分类：{data['category_name']}｜日期：{entry['entry_date']}"
        + (f"｜备注：{entry['note']}" if entry.get("note") else "")
    )


def main() -> None:
    parser = argparse.ArgumentParser(description="半夏钱包本机 Agent 窄工具 CLI")
    parser.add_argument(
        "--base-url",
        default=os.environ.get("BANXIA_LOCAL_URL", "http://127.0.0.1:8765"),
        help="本机后端地址（默认 http://127.0.0.1:8765）",
    )
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_sum = sub.add_parser("summary", help="查询某月生活收支与分类汇总 (ledger_get_summary)")
    p_sum.add_argument("--month", help="目标月份 YYYY-MM（默认北京时间当月）")
    p_sum.add_argument("--json", action="store_true", help="输出原始 JSON")

    p_add = sub.add_parser("add", help="新增单笔账本流水 (ledger_add_entry)")
    p_add.add_argument(
        "--type",
        required=True,
        choices=["expense", "income", "refund"],
        help="流水类型：expense(支出) / income(收入) / refund(退款冲减)",
    )
    p_add.add_argument("--yuan", required=True, help="人民币元金额（正数，如 30 或 15.80）")
    p_add.add_argument("--category", help="分类名称（如 餐饮、学习资料；不传默认归入 其他）")
    p_add.add_argument("--category-id", help="可选分类 ID（如 exp_study）")
    p_add.add_argument("--date", help="账务日期 YYYY-MM-DD（默认北京时间今天）")
    p_add.add_argument(
        "--channel", choices=["alipay", "wechat", "bank"], help="可选渠道"
    )
    p_add.add_argument("--channel-note", help="可选渠道备注")
    p_add.add_argument("--note", help="可选普通备注")
    p_add.add_argument("--op-id", help="可选幂等操作 ID（重试防重复入账）")
    p_add.add_argument("--json", action="store_true", help="输出原始 JSON")

    args = parser.parse_args()
    token = os.environ.get("BANXIA_AGENT_TOKEN", "").strip()
    if not token:
        print("错误：未设置环境变量 BANXIA_AGENT_TOKEN", file=sys.stderr)
        sys.exit(1)

    if args.cmd == "summary":
        cmd_summary(args, token, args.base_url)
    elif args.cmd == "add":
        cmd_add(args, token, args.base_url)


if __name__ == "__main__":
    main()
