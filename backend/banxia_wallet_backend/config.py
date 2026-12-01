"""运行配置加载。"""

from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class Settings:
    db_path: Path
    app_token: str
    agent_token: str
    agent_allowed_hosts: frozenset[str]
    host: str = "127.0.0.1"
    port: int = 8765
    recurring_interval_sec: int = 300

    @classmethod
    def from_env(cls) -> "Settings":
        db_raw = os.environ.get("BANXIA_DB_PATH", "./banxia_wallet.db").strip()
        app_token = os.environ.get("BANXIA_APP_TOKEN", "").strip()
        agent_token = os.environ.get("BANXIA_AGENT_TOKEN", "").strip()
        allowed_raw = os.environ.get(
            "BANXIA_AGENT_ALLOWED_HOSTS", "127.0.0.1,::1,localhost"
        )
        allowed_hosts = frozenset(
            h.strip() for h in allowed_raw.split(",") if h.strip()
        )
        host = os.environ.get("BANXIA_HOST", "127.0.0.1").strip()
        port = int(os.environ.get("BANXIA_PORT", "8765"))
        recurring_interval_sec = int(
            os.environ.get("BANXIA_RECURRING_INTERVAL_SEC", "300")
        )
        return cls(
            db_path=Path(db_raw),
            app_token=app_token,
            agent_token=agent_token,
            agent_allowed_hosts=allowed_hosts,
            host=host,
            port=port,
            recurring_interval_sec=recurring_interval_sec,
        )
