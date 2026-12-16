CREATE TABLE IF NOT EXISTS market_closes (
    provider_symbol text NOT NULL,
    currency text NOT NULL,
    session_date date NOT NULL,
    close double precision NOT NULL CHECK (close > 0 AND close < 'Infinity'),
    PRIMARY KEY (provider_symbol, currency, session_date)
);

CREATE TABLE IF NOT EXISTS market_close_coverage (
    provider_symbol text NOT NULL,
    currency text NOT NULL,
    covered datemultirange NOT NULL,
    PRIMARY KEY (provider_symbol, currency)
);
