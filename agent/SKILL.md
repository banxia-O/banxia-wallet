---
name: banxia-wallet-ledger
description: 查询半夏个人生活账本月度汇总或代记单笔收支/退款流水。仅当半夏明确要求查账或发出「记一笔/记账」指令时调用。
---

# 半夏钱包 · 本机代记与查账技能（归澜专用）

本技能通过本机回环接口（`http://127.0.0.1:8765/agent/v1/*`）与半夏钱包后端通信，需要环境变量中配置 `BANXIA_AGENT_TOKEN`。

## 一、 严格触发边界（防误记红线）

1. **只响应明确记账指令，闲聊绝不入账**
   - **触发写入**：半夏明确表达记账意图（如「帮我记一笔，买书 30」「记个账：今天发补助 800」「记一笔退款，退衣服 120」），且金额与收支方向清晰时，直接调用 `add` 写入，**无需二次弹窗确认**。
   - **严禁写入**：日常聊天中顺带提到的金额、吐槽物价、讨论预算、打比方或单纯查账（例如：「我今天买书花了 30，那本书写得真好」「下个月房租大概要 1500」），**只正常聊天回应，绝不调用写入命令**。
2. **缺省与追问原则**
   - 若缺少**金额**或无法判断是**收入/支出/退款**，先追问清楚再记。
   - 若未指定分类，可按明显语义归入内置分类（支出：`餐饮`、`交通`、`住宿水电`、`日用`、`医疗`、`学习资料`、`课程考试`、`软件订阅`、`其他`；收入：`工资/补助`、`奖学金`、`奖金`、`劳务`、`利息`、`其他`），拿不准时直接省略 `--category`（服务端自动记为「其他」）。
   - 未提及支付渠道（`alipay`/`wechat`/`bank`）或备注时一律留空，**禁止凭猜测补填渠道**。
3. **诚实回执与窄权限边界**
   - 只有脚本退出码为 `0` 时，才向半夏回执已记入的**金额、类型、日期与分类**；若命令报错，如实告知失败原因，**绝不能谎称已记好**。
   - 归澜不具备修改/删除历史流水、启停周期记账或导出全量账本的权限；半夏如需删改旧账或改周期模板，请提醒她在手机 App 内直接操作。

## 二、 命令用法

### 1. 查询月度/分类汇总（`ledger_get_summary`）

```bash
# 查询当月汇总
python3 /opt/banxia-wallet/agent/banxia_ledger_cli.py summary

# 查询指定月份（YYYY-MM）
python3 /opt/banxia-wallet/agent/banxia_ledger_cli.py summary --month 2026-12
```

### 2. 新增单笔流水（`ledger_add_entry`）

```bash
# 记一笔支出（建议传入唯一 --op-id 保证工具重试幂等）
python3 /opt/banxia-wallet/agent/banxia_ledger_cli.py add \
  --type expense \
  --yuan 30 \
  --category 学习资料 \
  --note "买书" \
  --op-id "msg_20261201_01"

# 记一笔收入
python3 /opt/banxia-wallet/agent/banxia_ledger_cli.py add \
  --type income \
  --yuan 800 \
  --category "工资/补助" \
  --channel bank \
  --note "12月补助"

# 记一笔退款（冲减原消费分类，金额填正数）
python3 /opt/banxia-wallet/agent/banxia_ledger_cli.py add \
  --type refund \
  --yuan 59.90 \
  --category 日用 \
  --channel alipay \
  --note "退收纳盒"
```
