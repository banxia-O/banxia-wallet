"""命令行启动入口：python -m banxia_wallet_backend"""

from __future__ import annotations

import uvicorn

from .app import create_app
from .config import Settings


def main() -> None:
    cfg = Settings.from_env()
    uvicorn.run(
        create_app(cfg),
        host=cfg.host,
        port=cfg.port,
        proxy_headers=False,  # Agent 接口严格识别本机 socket 地址，不被伪造 X-Forwarded-For 绕过
    )


if __name__ == "__main__":
    main()
