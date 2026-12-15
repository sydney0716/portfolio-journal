ALTER TABLE market_universe
    ADD COLUMN IF NOT EXISTS source text NOT NULL DEFAULT 'yahoo';

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conrelid = 'market_universe'::regclass
          AND conname = 'market_universe_source_check'
    ) THEN
        ALTER TABLE market_universe ADD CONSTRAINT market_universe_source_check
            CHECK (source IN ('toss', 'yahoo'));
    END IF;
END;
$$;
