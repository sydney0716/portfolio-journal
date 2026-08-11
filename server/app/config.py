from __future__ import annotations

import os
from dataclasses import dataclass

_DEFAULT_MARKET_INDEX_SYMBOLS = ("^GSPC", "^IXIC", "^KS11", "^KQ11")


@dataclass(frozen=True)
class Settings:
    database_url: str
    api_token: str
    server_id: str
    portfolio_id: str
    market_data_provider: str = "yfinance"
    market_index_symbols: tuple[str, ...] = _DEFAULT_MARKET_INDEX_SYMBOLS

    @classmethod
    def from_environment(cls) -> Settings:
        raw_index_symbols = os.environ.get(
            "PORTFOLIO_MARKET_INDEX_SYMBOLS",
            ",".join(_DEFAULT_MARKET_INDEX_SYMBOLS),
        )
        settings = cls(
            database_url=os.environ.get("DATABASE_URL", "").strip(),
            api_token=os.environ.get("PORTFOLIO_API_TOKEN", "").strip(),
            server_id=os.environ.get("PORTFOLIO_SERVER_ID", "").strip(),
            portfolio_id=os.environ.get("PORTFOLIO_ID", "primary").strip(),
            market_data_provider=os.environ.get(
                "PORTFOLIO_MARKET_DATA_PROVIDER",
                "yfinance",
            )
            .strip()
            .lower(),
            market_index_symbols=tuple(
                symbol.strip()
                for symbol in raw_index_symbols.split(",")
                if symbol.strip()
            ),
        )
        settings.validate()
        return settings

    def validate(self) -> None:
        if not self.database_url:
            raise RuntimeError("DATABASE_URL is required.")
        if len(self.api_token) < 32:
            raise RuntimeError(
                "PORTFOLIO_API_TOKEN must contain at least 32 characters."
            )
        if not self.server_id:
            raise RuntimeError(
                "PORTFOLIO_SERVER_ID is required and must remain stable."
            )
        if not self.portfolio_id:
            raise RuntimeError("PORTFOLIO_ID cannot be empty.")
        if self.market_data_provider not in {"disabled", "yfinance"}:
            raise RuntimeError(
                "PORTFOLIO_MARKET_DATA_PROVIDER must be disabled or yfinance."
            )
        if len(self.market_index_symbols) > 20:
            raise RuntimeError(
                "PORTFOLIO_MARKET_INDEX_SYMBOLS cannot contain more than 20 symbols."
            )
