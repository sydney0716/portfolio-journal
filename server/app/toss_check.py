from __future__ import annotations

from .config import toss_credentials_from_environment, validate_toss_credentials
from .toss import TossClient, TossUnavailable


def main() -> int:
    client_id, client_secret = toss_credentials_from_environment()
    try:
        validate_toss_credentials(client_id, client_secret)
    except RuntimeError as error:
        print(error)
        return 1
    if not client_id:
        print("Toss not configured")
        return 1

    client = TossClient(client_id, client_secret)
    try:
        client.authenticate()
    except TossUnavailable as error:
        print(f"token {error.category}")
        return 1
    print("token ok")

    failed = False
    for fetch, symbols in (
        (client.indicator_prices, ("KOSPI", "KOSDAQ")),
        (client.prices, ("005930", "AAPL")),
    ):
        try:
            prices = fetch(symbols)
        except TossUnavailable as error:
            for symbol in symbols:
                print(f"{symbol} {error.category}")
            failed = True
            continue
        for symbol in symbols:
            price = prices.get(symbol)
            if price is None:
                print(f"{symbol} missing-data")
                failed = True
            else:
                print(f"{symbol} ok {price.last_price}")

    try:
        rate = client.exchange_rate("USD", "KRW")
    except TossUnavailable as error:
        print(f"USD/KRW {error.category}")
        failed = True
    else:
        print(f"USD/KRW ok {rate}")
    return int(failed)


if __name__ == "__main__":
    raise SystemExit(main())
