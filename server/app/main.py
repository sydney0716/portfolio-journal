from __future__ import annotations

import asyncio
import re
import secrets
from collections.abc import Callable
from contextlib import asynccontextmanager
from datetime import datetime
from threading import Event, Thread
from typing import Annotated

from fastapi import Depends, FastAPI, Header, HTTPException, status
from fastapi.responses import JSONResponse
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from .brokers import fetch_kis_records, fetch_toss_records
from .closes import MarketClosesService
from .config import Settings
from .history import MarketHistoryService, MarketPreviousCloses
from .history_archive import HistoryArchiveWorker
from .kis import KisClient
from .market_data import (
    MarketDataProvider,
    MarketDataUnavailable,
    create_market_data_provider,
)
from .market_map import MarketMapService
from .models import (
    BrokerRecords,
    BrokerRecordsRequest,
    BrokerRecordsUnavailable,
    MarketDataClosesRequest,
    MarketDataClosesResponse,
    MarketDataHistoryRequest,
    MarketDataHistoryResponse,
    MarketDataSnapshotRequest,
    MarketDataSnapshotResponse,
    MarketMapRequest,
    MarketMapResponse,
    PortfolioStateResponse,
    PortfolioWriteRequest,
    SymbolSearchRequest,
    SymbolSearchResult,
)
from .store import (
    ApplicationStore,
    IdempotencyConflict,
    PostgresPortfolioStore,
    RevisionConflict,
    StoredPortfolio,
)
from .symbol_search import search_symbols
from .symbols import KoreanYahooSymbols
from .toss import TossClient

_IDEMPOTENCY_KEY = re.compile(r"^[A-Za-z0-9._~%:+/=-]{1,200}$")


def create_app(
    *,
    settings: Settings | None = None,
    store: ApplicationStore | None = None,
    market_data_provider: MarketDataProvider | None = None,
    market_history_now: Callable[[], datetime] | None = None,
    market_map_now: Callable[[], datetime] | None = None,
) -> FastAPI:
    if settings is None:
        resolved_settings = Settings.from_environment()
    else:
        settings.validate()
        resolved_settings = settings
    resolved_store = store or PostgresPortfolioStore(resolved_settings.database_url)
    toss_client = (
        TossClient(
            resolved_settings.toss_client_id, resolved_settings.toss_client_secret
        )
        if resolved_settings.toss_enabled
        else None
    )
    korean_symbols = KoreanYahooSymbols(toss_client) if toss_client else None
    kis_client = (
        KisClient(
            resolved_settings.kis_app_key,
            resolved_settings.kis_app_secret,
            resolved_settings.kis_account,
            resolved_store,
        )
        if resolved_settings.kis_enabled
        else None
    )
    previous_closes = (
        MarketPreviousCloses(resolved_store, now=market_history_now).load
        if toss_client
        else None
    )
    resolved_market_data_provider = market_data_provider or create_market_data_provider(
        resolved_settings,
        toss=toss_client,
        korean_symbols=korean_symbols,
        previous_closes=previous_closes,
    )
    resolved_market_history_service = MarketHistoryService(
        provider=resolved_market_data_provider,
        store=resolved_store,
        now=market_history_now,
    )
    market_closes_service = MarketClosesService(
        resolved_store,
        enabled=resolved_settings.market_data_provider != "disabled",
        korean_symbols=korean_symbols,
        now=market_history_now,
        max_workers=(
            resolved_store._pool.max_size
            if isinstance(resolved_store, PostgresPortfolioStore)
            else 8
        ),
    )
    market_map_service = MarketMapService(
        resolved_store,
        toss=toss_client,
        korean_symbols=korean_symbols,
        previous_closes=previous_closes,
        now=market_map_now,
    )
    bearer = HTTPBearer(auto_error=False)

    @asynccontextmanager
    async def lifespan(_: FastAPI):
        resolved_store.open()
        stop = Event()
        worker = None
        try:
            # An injected store opts out of production background work.
            if store is None and resolved_settings.market_data_provider != "disabled":
                archive = HistoryArchiveWorker(
                    resolved_store,
                    resolved_settings.portfolio_id,
                    toss=toss_client,
                    korean_symbols=korean_symbols,
                )
                worker = Thread(
                    target=archive.run,
                    args=(stop,),
                    name="history-archive",
                    daemon=True,
                )
                worker.start()
            yield
        finally:
            stop.set()
            if worker is not None and worker.ident is not None:
                await asyncio.to_thread(worker.join)
            resolved_store.close()

    app = FastAPI(
        title="Portfolio Journal API",
        version="1.0.0",
        lifespan=lifespan,
    )

    def authorize(
        credentials: HTTPAuthorizationCredentials | None = Depends(bearer),  # noqa: B008
    ) -> None:
        if (
            credentials is None
            or credentials.scheme.lower() != "bearer"
            or not secrets.compare_digest(
                credentials.credentials,
                resolved_settings.api_token,
            )
        ):
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Invalid credential.",
                headers={"WWW-Authenticate": "Bearer"},
            )

    def response_for(stored: StoredPortfolio) -> PortfolioStateResponse:
        return PortfolioStateResponse(
            serverId=resolved_settings.server_id,
            portfolioId=resolved_settings.portfolio_id,
            revision=stored.revision,
            updatedAt=stored.updated_at,
            ledger=stored.ledger,
        )

    @app.get("/health")
    def health() -> dict[str, str]:
        resolved_store.healthcheck()
        return {"status": "ok"}

    @app.post("/v1/brokers/records", dependencies=[Depends(authorize)])
    def broker_records(
        request: BrokerRecordsRequest,
    ) -> list[BrokerRecords | BrokerRecordsUnavailable]:
        return [
            fetch_toss_records(toss_client)
            if broker == "toss"
            else fetch_kis_records(kis_client, toss_client)
            for broker in sorted(request.brokers)
        ]

    @app.get(
        "/v1/portfolio",
        response_model=PortfolioStateResponse,
        response_model_by_alias=True,
        dependencies=[Depends(authorize)],
    )
    def get_portfolio() -> PortfolioStateResponse:
        stored = resolved_store.get(resolved_settings.portfolio_id)
        if stored is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Portfolio is not initialized.",
            )
        return response_for(stored)

    @app.put(
        "/v1/portfolio",
        response_model=PortfolioStateResponse,
        response_model_by_alias=True,
        dependencies=[Depends(authorize)],
    )
    def replace_portfolio(
        request: PortfolioWriteRequest,
        idempotency_key: Annotated[
            str | None,
            Header(alias="Idempotency-Key"),
        ] = None,
    ) -> PortfolioStateResponse | JSONResponse:
        if idempotency_key is None or not _IDEMPOTENCY_KEY.fullmatch(idempotency_key):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="A valid Idempotency-Key header is required.",
            )
        ledger = request.ledger.model_dump(by_alias=True, mode="json")
        try:
            stored = resolved_store.replace(
                owner_id=resolved_settings.portfolio_id,
                expected_revision=request.expected_revision,
                ledger=ledger,
                idempotency_key=idempotency_key,
            )
        except RevisionConflict as error:
            return JSONResponse(
                status_code=status.HTTP_409_CONFLICT,
                content={
                    "error": "revision_conflict",
                    "currentRevision": error.current_revision,
                },
            )
        except IdempotencyConflict:
            return JSONResponse(
                status_code=status.HTTP_409_CONFLICT,
                content={"error": "idempotency_key_reused"},
            )
        return response_for(stored)

    @app.post(
        "/v1/market-data/snapshot",
        response_model=MarketDataSnapshotResponse,
        response_model_by_alias=True,
        dependencies=[Depends(authorize)],
    )
    def get_market_data_snapshot(
        request: MarketDataSnapshotRequest,
    ) -> MarketDataSnapshotResponse:
        try:
            return resolved_market_data_provider.fetch_snapshot(request)
        except MarketDataUnavailable as error:
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail=str(error),
            ) from error

    @app.post(
        "/v1/market-data/history",
        response_model=MarketDataHistoryResponse,
        response_model_by_alias=True,
        dependencies=[Depends(authorize)],
    )
    def get_market_data_history(
        request: MarketDataHistoryRequest,
    ) -> MarketDataHistoryResponse:
        try:
            return resolved_market_history_service.fetch_history(request)
        except MarketDataUnavailable as error:
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail=str(error),
            ) from error

    @app.post(
        "/v1/market-data/closes",
        response_model=MarketDataClosesResponse,
        response_model_by_alias=True,
        dependencies=[Depends(authorize)],
    )
    def get_market_data_closes(
        request: MarketDataClosesRequest,
    ) -> MarketDataClosesResponse:
        return market_closes_service.fetch(request)

    @app.post(
        "/v1/market-data/map",
        response_model=MarketMapResponse,
        response_model_by_alias=True,
        dependencies=[Depends(authorize)],
    )
    def get_market_map(request: MarketMapRequest) -> MarketMapResponse:
        try:
            if resolved_settings.market_data_provider == "disabled":
                raise MarketDataUnavailable("Server market data is disabled.")
            return market_map_service.fetch_map(request.market)
        except MarketDataUnavailable as error:
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail=str(error),
            ) from error

    @app.post(
        "/v1/market-data/symbol-search",
        response_model=list[SymbolSearchResult],
        dependencies=[Depends(authorize)],
    )
    def get_symbol_search(request: SymbolSearchRequest) -> list[SymbolSearchResult]:
        try:
            if resolved_settings.market_data_provider == "disabled":
                raise MarketDataUnavailable("Server market data is disabled.")
            return search_symbols(request.query)
        except MarketDataUnavailable as error:
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail=str(error),
            ) from error

    return app
