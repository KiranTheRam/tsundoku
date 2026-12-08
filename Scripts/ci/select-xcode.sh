#!/bin/bash
# Selects Xcode on a GitHub macOS runner: $XCODE_VERSION (e.g. 27.2) when set,
# otherwise the newest non-beta Xcode installed on the image.
set -euo pipefail
echo "Installed:"; ls -d /Applications/Xcode*.app
if [ -n "${XCODE_VERSION:-}" ]; then
  app="/Applications/Xcode_${XCODE_VERSION}.app"
else
  app=$(ls -d /Applications/Xcode_*.app | grep -vi beta | sort -V | tail -1)
fi
sudo xcode-select -s "$app/Contents/Developer"
xcodebuild -version
