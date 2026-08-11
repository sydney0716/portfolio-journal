#!/bin/sh
set -eu

# Local macOS debug builds can be produced with an ad-hoc signature by Flutter/Xcode.
# On some macOS versions that app is killed before Dart starts. Re-sign Debug/Profile
# bundles with the first trusted local signing identity when one is available.

case "${CONFIGURATION:-}" in
  Debug|Profile)
    ;;
  *)
    exit 0
    ;;
esac

if [ -z "${TARGET_BUILD_DIR:-}" ] || [ -z "${FULL_PRODUCT_NAME:-}" ]; then
  echo "Portfolio Journal: signing context missing; skipping local re-sign"
  exit 0
fi

app_path="${TARGET_BUILD_DIR}/${FULL_PRODUCT_NAME}"
if [ ! -d "$app_path" ]; then
  echo "Portfolio Journal: app bundle not found at $app_path; skipping local re-sign"
  exit 0
fi

keychain="${PORTFOLIO_JOURNAL_CODESIGN_KEYCHAIN:-${MYFINANCE_CODESIGN_KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}}"
if [ ! -f "$keychain" ]; then
  echo "Portfolio Journal: keychain not found at $keychain; skipping local re-sign"
  exit 0
fi

identity="${PORTFOLIO_JOURNAL_CODESIGN_IDENTITY:-${MYFINANCE_CODESIGN_IDENTITY:-}}"
if [ -z "$identity" ]; then
  identity="$(security find-identity -v -p codesigning "$keychain" \
    | awk -F '"' '/"Apple Development:|Mac Developer:|Developer ID Application:/{ print $2; exit }')"
fi

if [ -z "$identity" ]; then
  echo "Portfolio Journal: no local signing identity found; leaving default Xcode signature"
  exit 0
fi

entitlements="${PROJECT_DIR:-}/Runner/DebugProfile.entitlements"
if [ ! -f "$entitlements" ]; then
  echo "Portfolio Journal: debug entitlements not found at $entitlements; skipping local re-sign"
  exit 0
fi

echo "Portfolio Journal: re-signing $app_path with local identity $identity"
/usr/bin/codesign \
  --force \
  --deep \
  --sign "$identity" \
  --keychain "$keychain" \
  --entitlements "$entitlements" \
  --timestamp=none \
  "$app_path"

/usr/bin/codesign --verify --deep --strict --verbose=2 "$app_path"
