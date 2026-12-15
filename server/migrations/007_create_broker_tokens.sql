CREATE TABLE IF NOT EXISTS broker_tokens (
    credential_key text PRIMARY KEY,
    token text NOT NULL,
    expires_at timestamptz NOT NULL
);
