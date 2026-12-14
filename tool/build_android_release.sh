#!/bin/sh
# Builds a signed release APK without Android Studio.
#
# Toolchain: JAVA_HOME and ANDROID_HOME when both are set, otherwise the
# shared tools in ~/.symphonai-app/android-tools (JDK 17 + Android SDK).
# Signing: a key created on the first run in
# ~/.portfolio-journal/android-signing (override with
# PORTFOLIO_JOURNAL_ANDROID_SIGNING_DIR). Back up release.p12 and password
# together: Android only installs updates signed with the same key.
set -eu
umask 077
cd "$(dirname "$0")/.."

android_platform=android-36

jdk_ready() {
    [ -n "$1" ] && [ -x "$1/bin/java" ] && [ -x "$1/bin/keytool" ]
}

sdk_ready() {
    [ -n "$1" ] && [ -x "$1/platform-tools/adb" ] && [ -d "$1/build-tools" ]
}

if jdk_ready "${JAVA_HOME:-}" && sdk_ready "${ANDROID_HOME:-}"; then
    :
else
    shared="$HOME/.symphonai-app/android-tools"
    JAVA_HOME=$(ls -d "$shared"/jdk-17* 2>/dev/null | tail -n 1)
    ANDROID_HOME="$shared/sdk"
    if ! jdk_ready "$JAVA_HOME" || ! sdk_ready "$ANDROID_HOME"; then
        echo 'Set JAVA_HOME (JDK 17) and ANDROID_HOME, or install the shared tools in ~/.symphonai-app/android-tools.' >&2
        exit 1
    fi
fi
ANDROID_SDK_ROOT="$ANDROID_HOME"
export JAVA_HOME ANDROID_HOME ANDROID_SDK_ROOT

if [ ! -s "$ANDROID_HOME/platforms/$android_platform/android.jar" ]; then
    sdkmanager=$(ls -d "$ANDROID_HOME"/cmdline-tools/*/bin/sdkmanager 2>/dev/null | tail -n 1)
    if [ -z "$sdkmanager" ]; then
        echo "Install platforms;$android_platform in $ANDROID_HOME." >&2
        exit 1
    fi
    echo "Installing SDK platform $android_platform"
    "$sdkmanager" --sdk_root="$ANDROID_HOME" "platforms;$android_platform"
fi

signing_dir=${PORTFOLIO_JOURNAL_ANDROID_SIGNING_DIR:-"$HOME/.portfolio-journal/android-signing"}
mkdir -p "$signing_dir"
chmod 700 "$signing_dir"
signing_dir=$(cd "$signing_dir" && pwd)
key="$signing_dir/release.p12"
password="$signing_dir/password"
if [ ! -s "$key" ] || [ ! -s "$password" ]; then
    if [ -e "$key" ] || [ -e "$password" ]; then
        echo "Signing files in $signing_dir are incomplete. Restore both from your backup." >&2
        exit 1
    fi
    staging=$(mktemp -d "$signing_dir/.new.XXXXXX")
    trap 'rm -rf "$staging"' EXIT
    openssl rand -hex 32 > "$staging/password"
    PORTFOLIO_JOURNAL_ANDROID_KEY_PASSWORD=$(cat "$staging/password")
    export PORTFOLIO_JOURNAL_ANDROID_KEY_PASSWORD
    "$JAVA_HOME/bin/keytool" -genkeypair -storetype PKCS12 \
        -keystore "$staging/release.p12" -alias portfolio-journal \
        -keyalg RSA -keysize 3072 -validity 10000 -dname 'CN=Portfolio Journal' \
        -storepass:env PORTFOLIO_JOURNAL_ANDROID_KEY_PASSWORD \
        -keypass:env PORTFOLIO_JOURNAL_ANDROID_KEY_PASSWORD
    # Hard links fail if another build created the key first; never replace it.
    ln "$staging/password" "$password"
    ln "$staging/release.p12" "$key"
    echo "Created a signing key in $signing_dir. Back up release.p12 and password together."
fi
PORTFOLIO_JOURNAL_ANDROID_KEYSTORE=$key
PORTFOLIO_JOURNAL_ANDROID_KEY_PASSWORD=$(cat "$password")
export PORTFOLIO_JOURNAL_ANDROID_KEYSTORE PORTFOLIO_JOURNAL_ANDROID_KEY_PASSWORD

flutter build apk --release "$@"
echo "build/app/outputs/flutter-apk/app-release.apk"
