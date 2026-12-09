#!/bin/bash
# Archives, verifies, uploads and distributes a TestFlight build from this Mac.
#
#   Scripts/testflight-local.sh [--group NAME] [--notes TEXT] [--build N] [--no-upload]
#
# Needs Config/AppStoreConnect.env (gitignored; see the .example next to it)
# and an Xcode account signed in for automatic signing. The build number is
# the next one free in App Store Connect, so CI and local builds never collide.
# A build uploaded moments ago is not listed there yet; if the upload fails
# with "Redundant Binary Upload", rerun with --build and the next number.
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; source Config/AppStoreConnect.env; set +a

GROUP="${TESTFLIGHT_GROUP:-}"
NOTES=""
UPLOAD=1
BUILD=""
while [ $# -gt 0 ]; do
  case "$1" in
    --group) GROUP="$2"; shift 2 ;;
    --notes) NOTES="$2"; shift 2 ;;
    --build) BUILD="$2"; shift 2 ;;
    --no-upload) UPLOAD=0; shift ;;
    *) echo "unknown option $1" >&2; exit 2 ;;
  esac
done

[ -n "$BUILD" ] || BUILD=$(swift Scripts/asc.swift next-build-number)
BRANCH=$(git rev-parse --abbrev-ref HEAD)
SHA=$(git rev-parse --short HEAD)
DIRTY=""
[ -z "$(git status --porcelain)" ] || DIRTY=" (uncommitted changes)"
echo "Build $BUILD from $BRANCH at $SHA$DIRTY"

rm -rf "Build/Tsundoku-$BUILD.xcarchive" "Build/Tsundoku-$BUILD-local" .archive-derived-data
xcodebuild archive -quiet \
  -project Tsundoku.xcodeproj -scheme Tsundoku -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "Build/Tsundoku-$BUILD.xcarchive" \
  -derivedDataPath .archive-derived-data \
  CURRENT_PROJECT_VERSION="$BUILD" CODE_SIGN_STYLE=Automatic -allowProvisioningUpdates
rm -rf .archive-derived-data

xcodebuild -exportArchive -archivePath "Build/Tsundoku-$BUILD.xcarchive" \
  -exportPath "Build/Tsundoku-$BUILD-local" \
  -exportOptionsPlist Config/ExportOptions-Local-export.plist -allowProvisioningUpdates
python3 Scripts/verify_export.py "$BUILD"
rm -rf "Build/Tsundoku-$BUILD-local/verify-unpacked"

if [ "$UPLOAD" = 0 ]; then echo "Verified build $BUILD locally; not uploaded."; exit 0; fi

xcodebuild -exportArchive -archivePath "Build/Tsundoku-$BUILD.xcarchive" \
  -exportPath "Build/Tsundoku-$BUILD-export" \
  -exportOptionsPlist Config/ExportOptions-Local-upload.plist -allowProvisioningUpdates
rm -rf "Build/Tsundoku-$BUILD-export"
echo "Uploaded build $BUILD; waiting for processing"

if [ -n "$GROUP" ]; then
  [ -n "$NOTES" ] || NOTES=$(printf 'Branch %s at %s%s\n\n%s' "$BRANCH" "$SHA" "$DIRTY" "$(git log -1 --format=%B | grep -v '^Co-Authored-By:')")
  swift Scripts/asc.swift distribute --build "$BUILD" --group "$GROUP" --notes "$NOTES"
fi
