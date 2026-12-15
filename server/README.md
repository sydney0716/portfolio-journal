# Portfolio Journal server

The app connects to a personal server for cross-device sync and price/chart
data. Transactions, journal entries, asset information, and opening cash
balances are saved to PostgreSQL on your server.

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

## Connect the app

On first launch, enter the server URL and API token in the Connect screen. The
app saves them in secure storage after connecting. Use HTTPS for a remote
server. HTTP is accepted only for loopback on the device running the app.
When the server is unavailable, an existing cache opens read-only.

For development, set both runtime environment variables to override saved
credentials:

```bash
PORTFOLIO_JOURNAL_SERVER_URL=http://127.0.0.1:8080 \
PORTFOLIO_JOURNAL_SERVER_TOKEN='the-private-api-token' \
flutter run -d macos
```

The app never saves the development override.

## Market data

- Prices are fetched through `yfinance` for stocks/ETFs, USD/KRW, and
  configured indices.
- BTC and ETH use Upbit.
- Candle freshness is reported as `fresh`, `cached`, or `stale`.

If you do not need price/chart lookup, set
`PORTFOLIO_MARKET_DATA_PROVIDER=disabled` to turn it off. Use
`PORTFOLIO_MARKET_INDEX_SYMBOLS` to customize indices.

### Toss Securities connection check

Set both `TOSS_CLIENT_ID` and `TOSS_CLIENT_SECRET` in the server environment
(or Compose's `.env`). Register the server's outbound IP with Toss. The check
reports token issuance, KOSPI/KOSDAQ, Samsung Electronics, Apple, and USD/KRW.
A successful token check replaces the active token for that Toss client ID.

```bash
docker compose run --rm --no-deps api python -m app.toss_check
```

For a local check, run `python -m app.toss_check` from `server/` with the two
environment variables set.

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

---

# Portfolio Journal server (한국어)

앱은 기기 간 연동과 시세 및 차트 조회를 위해 개인 서버에 연결합니다. 거래 내역,
투자 일지, 자산 정보, 초기 현금 잔액은 서버의 PostgreSQL에 저장됩니다.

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

## 앱에서 서버 연결

처음 실행하면 Connect 화면에 서버 URL과 API 토큰을 입력합니다. 연결에 성공하면
플랫폼의 보안 저장소에 두 값을 저장합니다. 원격 서버에는 HTTPS를 사용합니다.
HTTP는 앱이 실행되는 기기의 루프백 주소에서만 사용할 수 있습니다.
서버에 접속할 수 없으면 기존 캐시를 읽기 전용으로 엽니다.

개발 중에는 실행 환경에 두 환경 변수를 모두 설정해 저장된 연결 정보를 덮어쓸 수
있습니다.

```bash
PORTFOLIO_JOURNAL_SERVER_URL=http://127.0.0.1:8080 \
PORTFOLIO_JOURNAL_SERVER_TOKEN='the-private-api-token' \
flutter run -d macos
```

앱은 이 환경 변수 값을 저장하지 않습니다.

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
