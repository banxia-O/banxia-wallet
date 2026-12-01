# 半夏钱包 (Banxia Wallet)

个人生活收支账本：**Android 手机本地优先（Local-first），自托管服务器增量同步与周期自动入账，支持同机 Agent 窄权限查账与代记。**

> 完整产品与架构规格见 [docs/PRD_v0.3.md](./docs/PRD_v0.3.md)；归澜 VPS 部署指南见 [deploy/README.md](./deploy/README.md)。

---

## 核心特性

- **极简流水口径**：仅记录生活**支出**、**收入**与**消费退款冲减**；月报直接由流水汇总（`生活支出净额 = 支出 - 退款`，`生活结余 = 收入 - 生活支出净额`），不做手输账户余额或复式平账。
- **真正离线可用**：手机端内置完整 SQLite 账本与待同步操作队列（`pending_ops`），断网秒记、看账、筛选、5 秒瞬时撤销删除与导出 CSV；联网后按 `op_id` 幂等同步。
- **防漂移周期记账**：服务端按北京时间（`UTC+8`）单点生成到期周期流水，保存 `anchor_day` 锚定日（如 1 月 31 日 → 2 月 28 日 → 3 月 31 日）；支持暂停、修改未来及「当期已手记」原子关联消重。
- **双凭据权限隔离**：
  - 手机 App 走标准公网 HTTPS（`/api/v1/*` + `BANXIA_APP_TOKEN`），无需常驻 VPN/Tailscale，不与手机代理工具冲突；
  - 同机 Agent（归澜）走本机回环（`127.0.0.1` `/agent/v1/*` + 独立 `BANXIA_AGENT_TOKEN`），仅拥有查月报汇总与新增单笔流水权限，严禁删改旧账或公网访问。

---

## 仓库目录结构

```text
banxia-wallet/
├── app/            # Flutter Android 客户端（SQLite 离线队列 + 四大页面）
├── backend/        # FastAPI + SQLite 自托管同步与周期记账服务端
├── agent/          # 归澜（Hermes）本机零依赖窄工具 CLI 与 SKILL.md
├── deploy/         # systemd 服务、Caddy/Nginx HTTPS 反代模板与一键密钥生成脚本
└── docs/           # 产品与架构规格文档 (PRD v0.3)
```

---

## 本地测试与构建

### 1. 后端测试

```bash
cd backend
python -m venv .venv
.venv/bin/pip install -r requirements.txt
.venv/bin/pytest -v
```

### 2. Android 客户端测试与打包

```bash
cd app
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

生成的安装包位于 `app/build/app/outputs/flutter-apk/app-release.apk`。
