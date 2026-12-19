# Portfolio Journal

Brokerage apps show portfolio status and price movement well, but I found it
inconvenient to quickly review transaction history or leave notes on individual
trades. It was also hard to view several accounts together. On the other hand,
portfolio journal apps do not always include price movement or charts.

I wanted to write trade journals while trading, evaluate my trades, and study
from them later. I built this app so portfolio lookup, chart lookup, trade
history, and trade journaling could live in one place.

I also wanted it to work across my MacBook and Android phone, with sync through
a personal server.

## Features

| Feature | Preview |
| --- | --- |
| Dashboard | ![Dashboard](screenshots/dashboard.png) |
| Portfolio | ![Portfolio](screenshots/portfolio.png) |
| Asset info | ![Asset info](screenshots/asset_info.png) |
| Transactions / Journal | ![Transactions / Journal](screenshots/transaction.png) |

- Dashboard: see total value, daily movement, performance summary, market
  indicators, and a treemap for comparing positions.
- Portfolio: review holdings, cash, invested value, total value, and allocation
  by asset type, currency, or individual asset.
- Asset info: open one asset to check position details, recent transactions,
  asset notes, and candle charts when server history is available.
- Transactions / Journal: record settled transactions, write trade journals,
  and evaluate trades.

## Tech stack

- Flutter / Dart
- FastAPI
- PostgreSQL

## Requirements

- [Flutter](https://docs.flutter.dev/get-started/install) with a compatible
  Dart SDK
- macOS 12 or newer, Xcode, and CocoaPods for macOS builds
- Android Studio or Android SDK for Android builds
- Docker Compose if you host the server with Docker

Check your Flutter setup:

```bash
flutter doctor
flutter pub get
```

## Run the app

macOS:

```bash
flutter run -d macos
```

Android:

```bash
flutter devices
flutter run -d <device-id>
```

## Connect the app

Portfolio Journal always uses a personal server. On first launch, enter its
URL and API token on the Connect screen. After connecting, macOS saves them
in `~/Library/Application Support/com.portfoliojournal.app/server_credentials.json`,
a plain JSON file with owner-only permissions (0600). Android uses secure
storage. Transactions, journal entries, asset information, and opening cash
balances are saved in the server's PostgreSQL database. If the server is
unavailable, an existing cache opens read-only.

Set both `PORTFOLIO_JOURNAL_SERVER_URL` and `PORTFOLIO_JOURNAL_SERVER_TOKEN`
in the runtime environment to override the connection for development.
The app does not save these values.

See [server/README.md](server/README.md) for setup and first-ledger upload.

## Back up and restore an existing local ledger

Close the app before exporting or restoring so another process cannot change
the ledger during the operation. These commands operate on the local ledger;
they never upload or overwrite the server. `PORTFOLIO_JOURNAL_LOCAL_DATA_DIR`
can select a separate local data directory for development and testing.

```bash
dart run tool/portfolio_backup.dart export /path/to/backup.json
dart run tool/portfolio_backup.dart preview /path/to/backup.json
dart run tool/portfolio_backup.dart restore /path/to/backup.json \
  --confirm-restore --expect-current=<sha256-from-preview>
```

Export refuses an existing destination. Preview validates structure, accounting
replay, and the SHA-256 digest without changing stored data. Restore requires
the current local digest shown by preview and saves a separate
`investment_data_v1.json.before-restore.json` rollback backup. Restore that file
through the same preview/confirmation flow to undo a restore. For a new data
directory with no ledger, only `--confirm-restore` is needed.

Backups contain assets, opening cash, transactions, journals, and asset profiles.
Prices, candle caches, server credentials/sync metadata, and display/refresh
preferences are excluded. Keep backups private. SHA-256 detects accidental
changes; it does not encrypt the data.

The local-ledger tools prefer a valid main storage file, then `.previous`,
then `.tmp`. They preserve a damaged main as `.rejected` during recovery and
refuse to initialize an empty ledger over invalid recovery files. Server cache recovery requires a
matching ledger/metadata digest and remains read-only offline. File writes flush
data and atomically replace the main file without deleting it first; actual
power-loss durability still depends on the filesystem and device.

## Development and release checks

```bash
flutter analyze
flutter test
flutter build macos --debug
flutter build apk --debug
```

CI runs those checks plus Python 3.12/PostgreSQL 17 server tests against a
disposable database. Before distributing a release, use a separate test data
directory to verify create, close, reopen, and online/offline/reconnect flows.

`tool/build_android_release.sh` builds a signed release APK at
`build/app/outputs/flutter-apk/app-release.apk`. It uses `JAVA_HOME` (JDK 17)
and `ANDROID_HOME` when both are set. Otherwise it uses the shared tools in
`~/.symphonai-app/android-tools`. The first run creates `release.p12` and
`password` in `~/.portfolio-journal/android-signing`. Back up both files
together: Android installs updates only when they are signed with the same key.
An ignored `android/key.properties` file with `storeFile`, `storePassword`,
`keyAlias`, and `keyPassword` overrides that key. Release builds never fall back
to the debug signing key.

The macOS local signing workaround runs only when
`PORTFOLIO_JOURNAL_CODESIGN_IDENTITY` is explicitly set. An optional
`PORTFOLIO_JOURNAL_CODESIGN_KEYCHAIN` selects the keychain. Normal builds retain
Xcode's signature. No signing identity is selected automatically.

## Project layout

```text
lib/                  Flutter app source
server/               FastAPI/PostgreSQL server
tool/                 Maintenance and migration scripts
```

## License

[MIT](LICENSE)

---

# Portfolio Journal (한국어)

기존의 증권사 앱은 포트폴리오 조회와 가격 변동을 잘 보여주지만, 거래 내역을
간편하게 보거나 거래에 기록을 남기기에는 불편했습니다. 또한 여러 계좌를
통합해서 보기 어려웠습니다. 반대로 포트폴리오 기록 앱은 가격 변동이나 차트를
포함하지 않는 경우가 있었습니다.

거래를 하면서 매매 일지를 작성하고, 매매를 평가하고, 다시 보며 공부하고
싶었습니다. 그래서 직접 포트폴리오 조회, 차트 조회, 매매 기록 조회, 매매 일지
작성을 한 번에 할 수 있는 앱을 만들게 됐습니다.

또한 MacBook과 Android 휴대폰에서 함께 사용할 수 있는 cross-platform 앱으로
만들고 싶었고, 개인 서버를 이용해 기기 간 연동이 되게 했습니다.

## 주요 기능

| 기능 | 미리보기 |
| --- | --- |
| Dashboard | ![대시보드](screenshots/dashboard.png) |
| Portfolio | ![포트폴리오](screenshots/portfolio.png) |
| Asset info | ![자산 정보](screenshots/asset_info.png) |
| Transactions / Journal | ![거래 내역과 매매 일지](screenshots/transaction.png) |

- Dashboard: 메인 화면에서 전체 평가금액, 자산 비중, 일간 변동, 성과 요약,
  시장 지표, 보유 종목 트리맵을 함께 볼 수 있습니다.
- Portfolio: 현재 보유 종목, 현금, 투자금, 총액을 확인하고 자산 유형, 통화,
  개별 자산 기준으로 비중을 볼 수 있습니다.
- Asset info: 개별 자산 화면에서 보유 정보, 최근 거래, 자산 메모, 서버 기록이
  있을 때의 캔들 차트를 확인할 수 있습니다.
- Transactions / Journal: 실제 체결된 거래를 기록하고, 매매 일지를 남기며
  매매를 평가할 수 있습니다.

## 기술 스택

- Flutter / Dart
- FastAPI
- PostgreSQL

## 요구 사항

- 호환되는 Dart SDK가 포함된
  [Flutter](https://docs.flutter.dev/get-started/install)
- macOS 12 이상 및 macOS 빌드를 위한 Xcode와 CocoaPods
- Android 빌드를 위한 Android Studio 또는 Android SDK
- Docker로 서버를 운영한다면 Docker Compose

Flutter 환경을 확인합니다:

```bash
flutter doctor
flutter pub get
```

## 앱 실행

macOS:

```bash
flutter run -d macos
```

Android:

```bash
flutter devices
flutter run -d <device-id>
```

## 개인 서버 연결

Portfolio Journal은 항상 개인 서버에 연결합니다. 처음 실행하면 Connect 화면에
서버 URL과 API 토큰을 입력합니다. 연결에 성공하면 macOS는 두 값을
`~/Library/Application Support/com.portfoliojournal.app/server_credentials.json`에
소유자만 읽고 쓸 수 있는 일반 JSON 파일(0600)로 저장합니다. Android는 보안
저장소를 사용합니다. 거래 내역, 투자 일지, 자산 정보, 초기 현금 잔액은 서버의
PostgreSQL에 저장됩니다. 서버에 접속할 수 없으면 기존 캐시를 읽기 전용으로
엽니다.

개발 중에는 실행 환경에 `PORTFOLIO_JOURNAL_SERVER_URL`과
`PORTFOLIO_JOURNAL_SERVER_TOKEN`을 모두 설정해 연결 정보를 덮어쓸 수 있습니다.
앱은 이 환경 변수 값을 저장하지 않습니다.

서버 설정과 최초 장부 업로드 방법은 [server/README.md](server/README.md)를
참고하세요.

## 프로젝트 구조

```text
lib/                  Flutter 앱 소스
server/               FastAPI/PostgreSQL 서버
tool/                 유지보수 및 마이그레이션 스크립트
```

## 라이선스

[MIT](LICENSE)
