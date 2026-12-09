#!/bin/bash
# Writes the gitignored Config/Personal.xcconfig from repository variables.
# These values are public identifiers (team, bundle ID, OAuth client IDs).
set -euo pipefail
: "${TEAM:?DEVELOPMENT_TEAM repository variable is missing}"
: "${BUNDLE:?APP_BUNDLE_IDENTIFIER repository variable is missing}"
cat > Config/Personal.xcconfig <<XC
PERSONAL_DEVELOPMENT_TEAM = ${TEAM}
APP_BUNDLE_IDENTIFIER = ${BUNDLE}
PERSONAL_ANILIST_CLIENT_ID = ${ANILIST:-}
PERSONAL_MAL_CLIENT_ID = ${MAL:-}
XC
