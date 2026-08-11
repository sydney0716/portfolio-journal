# Portfolio Journal server

Use a personal server when you want cross-device sync or server-backed
price/chart data. In server mode, transactions, journal entries, asset
information, and opening cash balances are saved to PostgreSQL on your server.

## Setup

Copy `.env.example` to `.env`, generate private values with
`openssl rand -hex 32`, and keep `PORTFOLIO_SERVER_ID` stable across restarts
and deployments.

```bash
docker compose up --build -d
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

After updating the server code, rebuild the API image:

```bash
git pull
cd server
docker compose up --build -d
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
docker compose up --build -d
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

서버 코드를 업데이트한 뒤에는 API 이미지를 다시 빌드합니다:

```bash
git pull
cd server
docker compose up --build -d
curl https://your-domain.example/health
```

자산 이름이나 섹터가 비어 있으면
`docker compose exec api python -m app.asset_metadata_backfill`로 먼저 dry-run을
확인하고, 적용할 때만 `--confirm-write`를 붙입니다.
