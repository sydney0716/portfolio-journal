# Portfolio Journal server

Use a personal server when you want cross-device sync or server-backed
price/chart data. In server mode, transactions, journal entries, asset
information, and opening cash balances are saved to PostgreSQL on your server.

## Setup

Copy `.env.example` to `.env`, generate private values with
`openssl rand -hex 32`, and keep `PORTFOLIO_SERVER_ID` stable across restarts
and deployments.

```bash
docker compose up -d database
docker compose build api
docker compose run --rm --no-deps api python -m app.migrate
docker compose up -d api
curl http://127.0.0.1:8080/health
```

## Upload the first ledger

Run this from the Flutter project root after the server is ready. It refuses to
overwrite an initialized server.

```bash
PORTFOLIO_JOURNAL_SERVER_URL=http://127.0.0.1:8080 \
PORTFOLIO_JOURNAL_SERVER_TOKEN='the-private-api-token' \
dart run tool/initialize_portfolio_server.dart --confirm-upload
```

## Run the app in server mode

```bash
PORTFOLIO_JOURNAL_DATA_MODE=server \
PORTFOLIO_JOURNAL_SERVER_URL=http://127.0.0.1:8080 \
PORTFOLIO_JOURNAL_SERVER_TOKEN='the-private-api-token' \
flutter run -d macos
```

Without these settings, the app uses local mode.

## Market data

- Prices are fetched through `yfinance` for stocks/ETFs, USD/KRW, and
  configured indices.
- BTC and ETH use Upbit.
- Candle freshness is reported as `fresh`, `cached`, or `stale`.

If you do not need price/chart lookup, set
`PORTFOLIO_MARKET_DATA_PROVIDER=disabled` to turn it off. Use
`PORTFOLIO_MARKET_INDEX_SYMBOLS` to customize indices.

## Maintenance

After updating the server code, back up the database, then apply pending SQL
before restarting the API (see the complete backup/upgrade workflow below):

```bash
git pull
cd server
docker compose stop api
docker compose build api
docker compose run --rm --no-deps api python -m app.migrate
docker compose up -d api
curl https://your-domain.example/health
```

If asset names or sectors are missing, run
`docker compose exec api python -m app.asset_metadata_backfill` as a dry-run,
then repeat it with `--confirm-write`.

---

# Portfolio Journal server (한국어)

여러 기기간 연동이나, 서버 기반 시세/차트 데이터를 사용하고 싶다면, 서버에
연결할 수 있습니다. 거래 내역, 투자 일지, 자산 정보, 초기 현금 잔액이
개인 서버의 PostgreSQL에 저장됩니다.

## 설정

`.env.example`을 `.env`로 복사하고, `openssl rand -hex 32`로 비밀 값을 만든 뒤
필요한 값을 채웁니다. `PORTFOLIO_SERVER_ID`는 재시작이나 배포 후에도 같은 값을
사용해야합니다.

```bash
docker compose up -d database
docker compose build api
docker compose run --rm --no-deps api python -m app.migrate
docker compose up -d api
curl http://127.0.0.1:8080/health
```

## 최초 장부 업로드

서버 준비가 끝나면 Flutter 프로젝트 루트에서 실행합니다. 이미 초기화된 서버는
덮어쓰지 않습니다.

```bash
PORTFOLIO_JOURNAL_SERVER_URL=http://127.0.0.1:8080 \
PORTFOLIO_JOURNAL_SERVER_TOKEN='the-private-api-token' \
dart run tool/initialize_portfolio_server.dart --confirm-upload
```

## 서버 모드로 앱 실행

```bash
PORTFOLIO_JOURNAL_DATA_MODE=server \
PORTFOLIO_JOURNAL_SERVER_URL=http://127.0.0.1:8080 \
PORTFOLIO_JOURNAL_SERVER_TOKEN='the-private-api-token' \
flutter run -d macos
```

이 설정이 없으면 앱은 로컬 모드로 실행됩니다.

## 시세와 차트 데이터

- 시세는 `yfinance`를 통해 가져오며 주식/ETF, USD/KRW, 설정된 지수를 가져옵니다.
- BTC, ETH는 Upbit를 통해 시세를 가져옵니다.
- 캔들 상태는 `fresh`, `cached`, `stale`로 표시됩니다.

시세와 차트 조회가 필요 없다면 `PORTFOLIO_MARKET_DATA_PROVIDER=disabled`로 끌 수 있습니다.
지수 목록은 `PORTFOLIO_MARKET_INDEX_SYMBOLS`로 바꿀 수 있습니다.

## 유지보수

서버 코드를 업데이트하기 전에 데이터베이스를 백업합니다. API를 중지하고
마이그레이션을 적용한 뒤 다시 시작합니다. 전체 백업/업그레이드 명령은 아래
"Upgrade an existing database"를 참고합니다:

```bash
git pull
cd server
docker compose stop api
docker compose build api
docker compose run --rm --no-deps api python -m app.migrate
docker compose up -d api
curl https://your-domain.example/health
```

자산 이름이나 섹터가 비어 있으면
`docker compose exec api python -m app.asset_metadata_backfill`로 먼저 dry-run을
확인하고, 적용할 때만 `--confirm-write`를 붙입니다.

## Development checks and dependency versions

From `server/`, using Python 3.12 or newer:

```bash
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -c constraints.txt -e '.[dev]'
python -m ruff check .
python -m ruff format --check .
python -m pytest -q
```

`constraints.txt` records the tested application and development dependency
resolution. Docker uses the same constraints. Refresh it deliberately in a
clean environment and run the client/server contract and database checks before
updating it. Ruff and pytest are also pinned in `pyproject.toml`.

Set `TEST_DATABASE_URL` only to a disposable PostgreSQL database to include
integration and migration tests. The existing store fixture truncates portfolio
tables. Tests cover fresh setup, upgrades from migration 001, rollback of failed
migration batches, repeated upgrades, cross-range candle-cache parity, and
concurrent/idempotent writes. Without the URL, database tests are skipped.

## Upgrade an existing database

Run these commands from `server/` after updating the checkout. Keep a private
PostgreSQL backup before upgrading. Do not remove the database volume.

```bash
mkdir -p ../snapshots
docker compose exec -T database pg_dump -U portfolio -d portfolio -Fc > ../snapshots/portfolio-before-upgrade.dump
docker compose stop api
docker compose build api
docker compose up -d database
docker compose run --rm --no-deps api python -m app.migrate
docker compose up -d api
curl http://127.0.0.1:8080/health
```

The migration command uses the container's `DATABASE_URL`, records applied SQL
filenames in `schema_migrations`, and serializes concurrent upgrades. All pending
SQL and tracking changes commit in one transaction; a failed batch rolls back
and can be retried after resolving the error. It also supports installations
created before migration tracking existed. Initial SQL mounted by Compose only
runs when PostgreSQL creates a fresh volume; rebuilding the API alone does not
upgrade an existing database.

Migration 003 invalidates yfinance candles and fetch markers once because old
versions could label Korean daily sessions with the previous date. Quotes and
candles are replaceable cache data. It preserves the canonical portfolio and
Upbit cache. Daily candle timestamps encode the exchange session's calendar date
at midnight UTC; they are date labels, rather than exchange-open instants.

The setup sequence above also registers migrations for a fresh installation.
Always run the explicit migration step when updating the checkout.

## Canonical ledger contract and timestamps

The storage API supports KRW/USD assets and opening cash balances, base KRW,
ledger schemas 1/2, and `financial-calculation-policy-v3`. Current documents must
use finite numeric amounts, unique trimmed identities, timezone-bearing dates,
matching catalog asset identities, and valid journal links. Catalog names/sectors
win over stale embedded display metadata. Shared Dart/Python fixtures live in
`../fixtures/ledger_contract.json`. Invalid writes leave the server revision
unchanged; valid schema-v1 compatibility remains explicit.

Portfolio writes use **same-effect** idempotency: repeating an identical request
key/body never writes another revision, and returns the current portfolio even
if another write has occurred since the original request. Reusing a key with a
different body returns a conflict. The old `response_revision` database column
is retained for compatibility but is not used to replay historical responses.

Quote `marketTime` and snapshot/indicator `asOf` are provider observation times.
They are `null` when unavailable. `fetchedAt` separately records retrieval time;
it must not be interpreted as proof that a closed-market quote is current.

Metadata backfill remains preview-only unless `--confirm-write` is supplied.
Use `--correct-asset-types` to also inspect otherwise complete stock records for
stock-to-ETF corrections. `--overwrite-existing` is broader and may replace
currency/type metadata in historical asset snapshots; review a dry run and keep
a backup before choosing it.
