#!/usr/bin/env python3
"""一键生成服务端 .env 配置文件（含独立的 App 与归澜 Agent 随机高强度凭据）。"""

from __future__ import annotations

import argparse
import secrets
from pathlib import Path


def main() -> None:
    parser = argparse.ArgumentParser(description="生成半夏钱包服务端 .env")
    parser.add_argument(
        "--output",
        default="backend/.env",
        help="输出 .env 路径（默认: backend/.env）",
    )
    parser.add_argument(
        "--db-path",
        default="/var/lib/banxia-wallet/banxia_wallet.db",
        help="SQLite 数据库文件路径",
    )
    parser.add_argument("--port", type=int, default=8765, help="监听端口（默认 8765）")
    parser.add_argument("--force", action="store_true", help="覆盖已存在的目标文件")
    args = parser.parse_args()

    out_path = Path(args.output)
    if out_path.exists() and not args.force:
        raise SystemExit(f"目标文件已存在: {out_path}（如需重新生成请加 --force）")

    app_token = f"bx_app_{secrets.token_urlsafe(32)}"
    agent_token = f"bx_agt_{secrets.token_urlsafe(32)}"

    content = (
        f"BANXIA_DB_PATH={args.db_path}\n"
        f"BANXIA_HOST=127.0.0.1\n"
        f"BANXIA_PORT={args.port}\n"
        f"BANXIA_RECURRING_INTERVAL_SEC=300\n"
        f"BANXIA_AGENT_ALLOWED_HOSTS=127.0.0.1,::1,localhost\n"
        f"BANXIA_APP_TOKEN={app_token}\n"
        f"BANXIA_AGENT_TOKEN={agent_token}\n"
    )
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(content, encoding="utf-8")
    try:
        out_path.chmod(0o600)
    except OSError:
        pass

    print(f"已生成配置文件: {out_path}")
    print("-" * 60)
    print(f"[手机 App 填入] BANXIA_APP_TOKEN   = {app_token}")
    print(f"[归澜本机使用] BANXIA_AGENT_TOKEN = {agent_token}")
    print("-" * 60)


if __name__ == "__main__":
    main()
