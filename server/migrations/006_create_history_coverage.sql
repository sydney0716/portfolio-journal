CREATE TABLE IF NOT EXISTS market_history_coverage (
    provider text NOT NULL,
    provider_symbol text NOT NULL,
    adjusted boolean NOT NULL,
    market text NOT NULL,
    currency text NOT NULL,
    active boolean NOT NULL DEFAULT true,
    first_date date,
    last_date date,
    last_full_at timestamptz,
    last_error text,
    retry_at timestamptz,
    last_top_up date,
    last_rolling date,
    PRIMARY KEY (provider, provider_symbol, adjusted),
    CHECK (first_date <= last_date)
);
