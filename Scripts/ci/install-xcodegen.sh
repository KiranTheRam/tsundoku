#!/bin/bash
# Installs the XcodeGen version that produced the checked-in project.
set -euo pipefail
VERSION=2.45.3
curl -sSfL "https://github.com/yonaskolb/XcodeGen/releases/download/${VERSION}/xcodegen.zip" -o "$RUNNER_TEMP/xcodegen.zip"
unzip -q -o "$RUNNER_TEMP/xcodegen.zip" -d "$RUNNER_TEMP"
"$RUNNER_TEMP/xcodegen/bin/xcodegen" --version
