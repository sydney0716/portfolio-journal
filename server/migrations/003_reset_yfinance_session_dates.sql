-- Previous releases encoded Korean exchange midnight as the preceding UTC day.
-- Prices/candles are replaceable caches, never canonical accounting records.
-- This invalidation runs once through the versioned migration runner.
DELETE FROM market_candles WHERE provider = 'yfinance';
DELETE FROM market_candle_fetches WHERE provider = 'yfinance';
