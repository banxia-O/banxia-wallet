# 归澜 VPS 部署与接入指南

后端设计为在归澜所在的 Linux VPS 上以单进程 `FastAPI + SQLite` 运行，内存占用约 35~50 MB。

## 1. 在 VPS 上拉取代码并初始化环境

```bash
sudo mkdir -p /opt/banxia-wallet /var/lib/banxia-wallet
sudo git clone https://github.com/banxia-O/banxia-wallet.git /opt/banxia-wallet
cd /opt/banxia-wallet

python3 -m venv backend/.venv
backend/.venv/bin/pip install -r backend/requirements.txt

# 一键生成高强度随机双凭据（分别给手机 App 与同机归澜使用）
python3 deploy/generate_env.py --output backend/.env --db-path /var/lib/banxia-wallet/banxia_wallet.db
```

终端会打印两串独立密钥：
- `BANXIA_APP_TOKEN`：复制填入你 Android 手机「半夏钱包 -> 设置 -> 服务器同步」；
- `BANXIA_AGENT_TOKEN`：配入同机归澜（Hermes）的环境变量中。

## 2. 启动常驻服务与公网 HTTPS 反代

```bash
sudo cp deploy/banxia-wallet.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now banxia-wallet

# 本机健康自检
curl -s http://127.0.0.1:8765/healthz
```

随后按你 VPS 上已有的 Web 服务器选配反代（参考 [Caddyfile.example](./Caddyfile.example) 或 [nginx.conf.example](./nginx.conf.example)）：
- 仅转发 `/api/v1/*` 与 `/healthz` 到 `127.0.0.1:8765`；
- `/agent/*` 不走公网，由归澜在 VPS 本机直连 `http://127.0.0.1:8765`。

## 3. 接入归澜（Hermes）

1. 将 `BANXIA_AGENT_TOKEN=bx_agt_...` 写入归澜运行环境；
2. 将 `/opt/banxia-wallet/agent/SKILL.md` 挂载或复制到归澜的 skills 目录；
3. 本机自检命令：
   ```bash
   BANXIA_AGENT_TOKEN="你的_AGENT_TOKEN" python3 /opt/banxia-wallet/agent/banxia_ledger_cli.py summary
   ```
