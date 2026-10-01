#!/bin/sh

set -eu

if [ "${CONFIGURATION:-}" != "Release" ]; then
  exit 0
fi

missing=""

is_missing() {
  value=$(printf '%s' "$1" | tr -d '[:space:]')
  normalized=$(printf '%s' "$value" | tr '[:upper:]' '[:lower:]')
  [ -z "$value" ] \
    || printf '%s' "$value" | grep -q '\$(' \
    || printf '%s' "$value" | grep -q '^YOUR_' \
    || [ "$normalized" = "anilist-id" ] \
    || [ "$normalized" = "mal-id" ]
}

if is_missing "${ANILIST_CLIENT_ID:-}"; then
  missing="ANILIST_CLIENT_ID"
fi

if is_missing "${MAL_CLIENT_ID:-}"; then
  if [ -n "$missing" ]; then
    missing="$missing, MAL_CLIENT_ID"
  else
    missing="MAL_CLIENT_ID"
  fi
fi

if [ -n "$missing" ]; then
  echo "error: Release OAuth configuration is missing: $missing. Add the public client IDs to Config/Personal.xcconfig before archiving." >&2
  exit 1
fi
