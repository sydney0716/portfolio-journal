CREATE TABLE IF NOT EXISTS market_universe (
    market text PRIMARY KEY,
    built_at timestamptz NOT NULL,
    members jsonb NOT NULL CHECK (jsonb_typeof(members) = 'array')
);
