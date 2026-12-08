#!/bin/bash
# Selects Xcode on a GitHub macOS runner: $XCODE_VERSION (e.g. 27.2) when set,
# otherwise the newest released Xcode (no betas or release candidates) installed on the image.
set -euo pipefail
echo "Installed:"; ls -d /Applications/Xcode*.app
if [ -n "${XCODE_VERSION:-}" ]; then
  app="/Applications/Xcode_${XCODE_VERSION}.app"
else
  app=$(ls -d /Applications/Xcode_*.app | grep -viE 'beta|release_candidate|_rc' | sort -V | tail -1)
fi
sudo xcode-select -s "$app/Contents/Developer"
xcodebuild -version
