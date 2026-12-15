"""Provider symbol mapping shared by quotes, history, and maintenance."""

from collections.abc import Callable, Iterable
from datetime import UTC, datetime, timedelta
from threading import Lock

from .toss import TossClient, TossUnavailable

_YAHOO_KR_SUFFIXES = {"KOSPI": ".KS", "KOSDAQ": ".KQ"}


def provider_symbols_for(ticker: str, market: str) -> tuple[str, ...]:
    normalized = ticker.strip().upper()
    if not normalized:
        return ()
    if market.strip().upper() == "KR" and not normalized.endswith((".KS", ".KQ")):
        return (f"{normalized}.KS", f"{normalized}.KQ")
    return (normalized,)


def korean_listing_code(ticker: str) -> str:
    return ticker.strip().upper().removesuffix(".KS").removesuffix(".KQ")


def upbit_history_symbol(ticker: str, currency: str) -> str | None:
    code = ticker.strip().upper().removeprefix("KRW-")
    if currency.upper() == "KRW" and code.isascii() and code.isalnum():
        return f"KRW-{code}"
    return None


class KoreanYahooSymbols:
    def __init__(
        self, toss: TossClient, *, now: Callable[[], datetime] | None = None
    ) -> None:
        self._toss = toss
        self._now = now or (lambda: datetime.now(UTC))
        self._cache: dict[str, tuple[datetime, str | None]] = {}
        self._lock = Lock()

    def resolve(self, tickers: Iterable[str]) -> dict[str, str]:
        """Return suffixes keyed by the normalized, suffix-free listing code."""
        codes = tuple(dict.fromkeys(filter(None, map(korean_listing_code, tickers))))
        with self._lock:
            now = self._now()
            missing = [
                code
                for code in codes
                if code not in self._cache or self._cache[code][0] <= now
            ]
            if missing:
                try:
                    markets = self._toss.stocks(missing)
                except TossUnavailable:
                    # Expired listings are not safe for routing an exchange-specific query.
                    pass
                else:
                    expires = self._now() + timedelta(days=1)
                    for code in missing:
                        suffix = _YAHOO_KR_SUFFIXES.get(markets.get(code, ""))
                        self._cache[code] = (expires, code + suffix if suffix else None)
            return {
                code: symbol
                for code in codes
                if (entry := self._cache.get(code)) is not None
                and entry[0] > now
                and (symbol := entry[1]) is not None
            }
