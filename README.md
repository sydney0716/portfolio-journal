# Portfolio Journal

Brokerage apps show portfolio status and price movement well, but I found it
inconvenient to quickly review transaction history or leave notes on individual
trades. It was also hard to view several accounts together. On the other hand,
portfolio journal apps do not always include price movement or charts.

I wanted to write trade journals while trading, evaluate my trades, and study
from them later. I built this app so portfolio lookup, chart lookup, trade
history, and trade journaling could live in one place.

I also wanted it to work across my MacBook and Android phone, with optional
sync through a personal server.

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
- macOS 12 or newer and Xcode for macOS builds
- Android Studio or Android SDK for Android builds
- Docker Compose if you want to run the optional server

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

## Optional server mode

If you want cross-device sync or server-backed price/chart data, you can
connect a personal server. In server mode, transactions, journal entries, asset
information, and opening cash balances are saved to PostgreSQL on your server.

Server setup, upload, and server-mode run instructions are in
[server/README.md](server/README.md).

## Back up and restore local data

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

Startup prefers a valid main storage file, then `.previous`, then `.tmp`. It
preserves a damaged main as `.rejected` before recovery and refuses to initialize
an empty ledger over invalid recovery files. Server cache recovery requires a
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
server/               Optional FastAPI/PostgreSQL server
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
- macOS 12 이상 및 macOS 빌드를 위한 Xcode
- Android 빌드를 위한 Android Studio 또는 Android SDK
- 개인 서버를 사용한다면, Docker Compose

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

여러 기기 간 연동이나 서버 기반 시세/차트 데이터를 사용하고 싶다면 개인 서버를
연결할 수 있습니다. 서버 모드에서는 거래 내역, 투자 일지, 자산 정보, 초기 현금
잔액이 개인 서버의 PostgreSQL에 저장됩니다.

서버 설정, 업로드, 서버 모드 실행 방법은
[server/README.md](server/README.md)에 있습니다.

## 프로젝트 구조

```text
lib/                  Flutter 앱 소스
server/               선택적 FastAPI/PostgreSQL 서버
tool/                 유지보수 및 마이그레이션 스크립트
```

## 라이선스

[MIT](LICENSE)
