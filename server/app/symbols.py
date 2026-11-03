"""Pure provider symbol mapping shared by quotes, history, and maintenance."""


def provider_symbols_for(ticker: str, market: str) -> tuple[str, ...]:
    normalized = ticker.strip().upper()
    if not normalized:
        return ()
    if market.strip().upper() == "KR" and not normalized.endswith((".KS", ".KQ")):
        return (f"{normalized}.KS", f"{normalized}.KQ")
    return (normalized,)
