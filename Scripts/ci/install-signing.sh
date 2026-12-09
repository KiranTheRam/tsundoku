#!/bin/bash
# Installs the CI distribution certificate and App Store profiles on a GitHub
# runner, and writes the App Store Connect API key. Values come from the
# `testflight` environment secrets and are never echoed.
set -euo pipefail
: "${DIST_CERT_P12_BASE64:?}" "${DIST_CERT_PASSWORD:?}" "${APP_PROFILE_BASE64:?}" "${WIDGET_PROFILE_BASE64:?}" "${ASC_KEY_P8:?}" "${ASC_KEY_ID:?}"

KEYCHAIN="$RUNNER_TEMP/signing.keychain-db"
KEYCHAIN_PASSWORD=$(uuidgen)
security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security set-keychain-settings -lut 21600 "$KEYCHAIN"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
printf '%s' "$DIST_CERT_P12_BASE64" | base64 --decode > "$RUNNER_TEMP/dist.p12"
security import "$RUNNER_TEMP/dist.p12" -P "$DIST_CERT_PASSWORD" -A -t cert -f pkcs12 -k "$KEYCHAIN" >/dev/null
rm -f "$RUNNER_TEMP/dist.p12"
security set-key-partition-list -S apple-tool:,apple: -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null
security list-keychains -d user -s "$KEYCHAIN" $(security list-keychains -d user | tr -d '"')

for dir in "$HOME/Library/MobileDevice/Provisioning Profiles" "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"; do
  mkdir -p "$dir"
  printf '%s' "$APP_PROFILE_BASE64" | base64 --decode > "$dir/tsundoku-ci-app.mobileprovision"
  printf '%s' "$WIDGET_PROFILE_BASE64" | base64 --decode > "$dir/tsundoku-ci-widgets.mobileprovision"
done

mkdir -p "$RUNNER_TEMP/asc"
printf '%s' "$ASC_KEY_P8" > "$RUNNER_TEMP/asc/AuthKey_${ASC_KEY_ID}.p8"
echo "ASC_KEY_PATH=$RUNNER_TEMP/asc/AuthKey_${ASC_KEY_ID}.p8" >> "$GITHUB_ENV"
echo "Signing installed"
