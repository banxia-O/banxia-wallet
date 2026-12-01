"""FastAPI 应用入口、双凭据权限隔离与周期记账后台巡检任务。"""

from __future__ import annotations

import asyncio
import contextlib
import logging
import secrets
from contextlib import asynccontextmanager
from typing import AsyncIterator

from fastapi import Depends, FastAPI, HTTPException, Query, Request, status
from fastapi.responses import JSONResponse
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from .config import Settings
from .dates import current_month_beijing_str
from .db import Database
from .models import (
    AgentAddEntryIn,
    AgentAddEntryOut,
    MonthlySummaryOut,
    RecurringCreateIn,
    RecurringLinkManualIn,
    RecurringOccurrenceOut,
    RecurringTemplateOut,
    RecurringUpdateIn,
    SyncPullResponse,
    SyncPushRequest,
    SyncPushResponse,
)
from .service import LedgerError, LedgerService

logger = logging.getLogger("banxia_wallet")
bearer_scheme = HTTPBearer(auto_error=False)


def create_app(settings: Settings | None = None) -> FastAPI:
    cfg = settings or Settings.from_env()
    db = Database(cfg.db_path)
    service = LedgerService(db)

    @asynccontextmanager
    async def lifespan(_app: FastAPI) -> AsyncIterator[None]:
        # 启动时立即补跑一次已到期的周期流水
        try:
            service.run_due_recurring()
        except Exception:
            logger.exception("启动阶段周期记账检查异常")

        stop_event = asyncio.Event()

        async def _periodic_worker() -> None:
            interval = max(10, cfg.recurring_interval_sec)
            while not stop_event.is_set():
                try:
                    await asyncio.wait_for(stop_event.wait(), timeout=interval)
                except asyncio.TimeoutError:
                    try:
                        await asyncio.to_thread(service.run_due_recurring)
                    except Exception:
                        logger.exception("定时周期记账巡检异常")

        task = (
            asyncio.create_task(_periodic_worker())
            if cfg.recurring_interval_sec > 0
            else None
        )
        try:
            yield
        finally:
            stop_event.set()
            if task is not None:
                task.cancel()
                with contextlib.suppress(asyncio.CancelledError):
                    await task

    app = FastAPI(
        title="半夏钱包后端 (Banxia Wallet Server)",
        version="0.1.0",
        docs_url=None,
        redoc_url=None,
        openapi_url=None,
        lifespan=lifespan,
    )
    app.state.settings = cfg
    app.state.service = service

    @app.exception_handler(LedgerError)
    async def _handle_ledger_error(_req: Request, exc: LedgerError) -> JSONResponse:
        return JSONResponse(
            status_code=exc.status_code,
            content={"detail": exc.message},
        )

    def require_app_auth(
        creds: HTTPAuthorizationCredentials | None = Depends(bearer_scheme),
    ) -> None:
        if not cfg.app_token:
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail="服务端尚未配置 BANXIA_APP_TOKEN",
            )
        if creds is None or creds.scheme.lower() != "bearer" or not creds.credentials:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="缺少客户端 Bearer 凭据",
            )
        token = creds.credentials
        if secrets.compare_digest(token, cfg.app_token):
            return
        if cfg.agent_token and secrets.compare_digest(token, cfg.agent_token):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Agent 凭据无权访问客户端同步、删改或模板管理接口",
            )
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="客户端凭据无效或已撤销",
        )

    def require_agent_auth(
        request: Request,
        creds: HTTPAuthorizationCredentials | None = Depends(bearer_scheme),
    ) -> None:
        if not cfg.agent_token:
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail="服务端尚未配置 BANXIA_AGENT_TOKEN",
            )
        client_host = request.client.host if request.client else ""
        has_proxy_hdr = bool(
            request.headers.get("x-forwarded-for")
            or request.headers.get("forwarded")
            or request.headers.get("x-real-ip")
        )
        if client_host not in cfg.agent_allowed_hosts or has_proxy_hdr:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Agent 接口仅允许服务器本机直连调用，禁止经公网反代访问",
            )
        if creds is None or creds.scheme.lower() != "bearer" or not creds.credentials:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="缺少 Agent Bearer 凭据",
            )
        if not secrets.compare_digest(creds.credentials, cfg.agent_token):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Agent 凭据无效或无权访问",
            )

    # ---------------- 健康检查 ----------------

    @app.get("/healthz")
    def healthz() -> dict[str, str]:
        return {"status": "ok"}

    # ---------------- 手机客户端 API ----------------

    @app.post(
        "/api/v1/sync/push",
        response_model=SyncPushResponse,
        dependencies=[Depends(require_app_auth)],
    )
    def sync_push(req: SyncPushRequest) -> SyncPushResponse:
        return service.push_operations(req.operations)

    @app.get(
        "/api/v1/sync/pull",
        response_model=SyncPullResponse,
        dependencies=[Depends(require_app_auth)],
    )
    def sync_pull(since_seq: int = Query(default=0, ge=0)) -> SyncPullResponse:
        return service.pull_changes(since_seq=since_seq)

    @app.get(
        "/api/v1/summary",
        response_model=MonthlySummaryOut,
        dependencies=[Depends(require_app_auth)],
    )
    def app_monthly_summary(
        month: str | None = Query(default=None),
    ) -> MonthlySummaryOut:
        return service.get_monthly_summary(month or current_month_beijing_str())

    @app.get(
        "/api/v1/recurring",
        response_model=list[RecurringTemplateOut],
        dependencies=[Depends(require_app_auth)],
    )
    def list_recurring() -> list[RecurringTemplateOut]:
        return service.list_recurring_templates()

    @app.post(
        "/api/v1/recurring",
        response_model=RecurringTemplateOut,
        status_code=status.HTTP_201_CREATED,
        dependencies=[Depends(require_app_auth)],
    )
    def create_recurring(req: RecurringCreateIn) -> RecurringTemplateOut:
        return service.create_recurring_template(req)

    @app.patch(
        "/api/v1/recurring/{template_id}",
        response_model=RecurringTemplateOut,
        dependencies=[Depends(require_app_auth)],
    )
    def update_recurring(
        template_id: str, req: RecurringUpdateIn
    ) -> RecurringTemplateOut:
        return service.update_recurring_template(template_id, req)

    @app.post(
        "/api/v1/recurring/{template_id}/link-manual",
        dependencies=[Depends(require_app_auth)],
    )
    def link_recurring_manual(
        template_id: str, req: RecurringLinkManualIn
    ) -> dict[str, RecurringTemplateOut | RecurringOccurrenceOut]:
        tpl, occ = service.link_manual_occurrence(template_id, req)
        return {"template": tpl, "occurrence": occ}

    # ---------------- 归澜 Agent 本地窄接口 ----------------

    @app.get(
        "/agent/v1/summary",
        response_model=MonthlySummaryOut,
        dependencies=[Depends(require_agent_auth)],
    )
    def agent_get_summary(
        month: str | None = Query(default=None),
    ) -> MonthlySummaryOut:
        return service.get_monthly_summary(month or current_month_beijing_str())

    @app.post(
        "/agent/v1/entries",
        response_model=AgentAddEntryOut,
        dependencies=[Depends(require_agent_auth)],
    )
    def agent_add_entry(req: AgentAddEntryIn) -> AgentAddEntryOut:
        return service.agent_add_entry(req)

    return app
