from __future__ import annotations

import os
import re
from dataclasses import dataclass, field

_DEFAULT_MARKET_INDEX_SYMBOLS = ("^GSPC", "^IXIC", "^KS11", "^KQ11")


def toss_credentials_from_environment() -> tuple[str, str]:
    return (
        os.environ.get("TOSS_CLIENT_ID", "").strip(),
        os.environ.get("TOSS_CLIENT_SECRET", "").strip(),
    )


def validate_toss_credentials(client_id: str, client_secret: str) -> None:
    if client_id and not client_secret:
        raise RuntimeError("TOSS_CLIENT_SECRET is required when TOSS_CLIENT_ID is set.")
    if client_secret and not client_id:
        raise RuntimeError("TOSS_CLIENT_ID is required when TOSS_CLIENT_SECRET is set.")


@dataclass(frozen=True)
class Settings:
    database_url: str
    api_token: str
    server_id: str
    portfolio_id: str
    market_data_provider: str = "yfinance"
    market_index_symbols: tuple[str, ...] = _DEFAULT_MARKET_INDEX_SYMBOLS
    toss_client_id: str = field(default="", repr=False)
    toss_client_secret: str = field(default="", repr=False)
    kis_app_key: str = field(default="", repr=False)
    kis_app_secret: str = field(default="", repr=False)
    kis_account: str = field(default="", repr=False)

    @property
    def toss_enabled(self) -> bool:
        return bool(self.toss_client_id and self.toss_client_secret)

    @property
    def kis_enabled(self) -> bool:
        return bool(self.kis_app_key and self.kis_app_secret and self.kis_account)

    @classmethod
    def from_environment(cls) -> Settings:
        toss_client_id, toss_client_secret = toss_credentials_from_environment()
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
            toss_client_id=toss_client_id,
            toss_client_secret=toss_client_secret,
            kis_app_key=os.environ.get("KIS_APP_KEY", "").strip(),
            kis_app_secret=os.environ.get("KIS_APP_SECRET", "").strip(),
            kis_account=os.environ.get("KIS_ACCOUNT", "").strip(),
        )
        settings.validate()
        return settings

    def validate(self) -> None:
        validate_toss_credentials(self.toss_client_id, self.toss_client_secret)
        if any((self.kis_app_key, self.kis_app_secret, self.kis_account)):
            if not self.kis_enabled:
                raise RuntimeError(
                    "Set all three KIS configuration values or leave them empty."
                )
            if not re.fullmatch(r"[0-9]{8}-[0-9]{2}", self.kis_account):
                raise RuntimeError("KIS_ACCOUNT must have the format ########-##.")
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
