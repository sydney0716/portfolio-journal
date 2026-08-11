CREATE TABLE IF NOT EXISTS market_candles (
    provider text NOT NULL,
    provider_symbol text NOT NULL,
    interval text NOT NULL,
    adjusted boolean NOT NULL,
    time timestamptz NOT NULL,
    open numeric NOT NULL CHECK (open > 0),
    high numeric NOT NULL CHECK (high > 0),
    low numeric NOT NULL CHECK (low > 0),
    close numeric NOT NULL CHECK (close > 0),
    volume numeric NOT NULL CHECK (volume >= 0),
    currency text NOT NULL,
    fetched_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (provider, provider_symbol, interval, adjusted, time)
);

CREATE TABLE IF NOT EXISTS market_candle_fetches (
    provider text NOT NULL,
    provider_symbol text NOT NULL,
    interval text NOT NULL,
    adjusted boolean NOT NULL,
    range_name text NOT NULL,
    currency text NOT NULL,
    fetched_at timestamptz NOT NULL,
    PRIMARY KEY (provider, provider_symbol, interval, adjusted, range_name)
);

CREATE INDEX IF NOT EXISTS market_candle_fetches_fetched_at_idx
    ON market_candle_fetches (fetched_at);
