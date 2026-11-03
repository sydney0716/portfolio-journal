CREATE TABLE IF NOT EXISTS portfolio_state (
    owner_id text PRIMARY KEY,
    revision bigint NOT NULL CHECK (revision > 0),
    ledger jsonb NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS portfolio_requests (
    owner_id text NOT NULL,
    idempotency_key text NOT NULL,
    request_hash text NOT NULL,
    -- Deprecated compatibility field: retries have same-effect semantics and
    -- return current state, rather than replaying a historical response.
    response_revision bigint NOT NULL CHECK (response_revision > 0),
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (owner_id, idempotency_key)
);

CREATE INDEX IF NOT EXISTS portfolio_requests_created_at_idx
    ON portfolio_requests (created_at);
