# One-tap tracker OAuth setup

Date: 2026-09-30
Branch: `claude/1.1-features`
Marketing version/build: 1.1 (90, unchanged)
Distribution: local implementation only; no archive or upload

## Scope

This work implements `anilist updates/02-one-tap-oauth-setup.md` on top of the
tracker safety changes from workstream 01.

At initial implementation time, the repository had no registered public AniList
or MyAnimeList client IDs. Creating or changing those provider applications was
outside the brief. The app supports the intended one-tap production flow when
the two public IDs are supplied through the existing ignored
`Config/Personal.xcconfig`, while an explicit Release preflight prevents an
unusable archive from being produced. The preflight reports only missing setting
names and never prints configured values. A later local live validation supplied
both public IDs without committing them; see
`Integration/TRACKER_WORKSTREAMS_01_03_LIVE_VALIDATION.md`.

## Configuration and migration

- `TrackerClientIDConfiguration` resolves an intentional manual override first,
  the bundled Info.plist value second, and otherwise reports unavailable.
- The normal Settings UI no longer asks for a Client ID. Self-built installs can
  use a subordinate Advanced disclosure and can reset an override to the bundled
  default.
- Existing nonempty legacy values migrate as intentional overrides. Known test
  placeholders `anilist-id` and `mal-id` are removed at local, CloudKit, and
  synchronizable-Keychain reconciliation boundaries.
- `project.yml` owns a Release build phase backed by
  `Scripts/validate_tracker_oauth_configuration.sh`. XcodeGen regenerated the
  checked-in project.

## OAuth and account state

- AniList retains its native-client implicit grant and registered
  `komgareader://oauth/anilist` callback. MyAnimeList retains authorization-code
  PKCE and `komgareader://oauth/mal`.
- Every attempt uses a fresh 256-bit URL-safe state value, expires after ten
  minutes, accepts only the exact service callback, consumes exactly once, and
  rejects missing/mismatched/replayed state or missing credentials.
- Provider denial callbacks produce a bounded user-facing explanation.
- A service permits only one authorization attempt at a time. Closing the web
  authorization sheet is cancellation rather than a tracker error, and the UI
  exposes Cancel while connecting.
- AniList `expires_in` is retained when present, with JWT `exp` as a fallback.
  MAL access expiry and refresh-token rotation are retained.
- Tokens are stored only after an authenticated identity request succeeds.
  Account identity, verification time, and access expiry are persisted separately
  in the tracker-only credential store.
- Relaunch/settings refresh actively verifies accounts. The observable state is
  one of not connected, connecting, verified connected, reconnect required, or
  temporarily unavailable; token presence alone is never connected.
- MAL refresh remains single-flight, verifies identity before committing rotated
  credentials, and converts revoked/invalid refresh credentials into reconnect
  required while keeping the prior account identity for explanation.
- Disconnect deletes tokens and account identity but preserves series links.
  Removing links is a separate destructive confirmation and also removes only
  that service's queued tracker updates.
- A post-connect callback is available for the resumable automatic library scan
  introduced by workstream 03. Workstream 02 does not implement that scanner.

## Validation

- Focused OAuth/configuration suite: 19 passed, 0 failed, 0 skipped.
- Complete unit suite on iOS 26.5 iPhone 17 Pro simulator: 274 passed,
  0 failed, 1 credential-gated live test skipped.
- Generic Release simulator analysis completed without diagnostics when supplied
  redacted fixture public IDs.
- Direct preflight checks passed for Debug, for a configured Release, and rejected
  an unconfigured Release with both missing setting names.
- A signed local Debug build with redacted fixture IDs installed and launched on
  the configured iPhone simulator. Home populated normally. Simulator logs showed
  the existing no-iCloud-account/App Intents simulator noise and no tracker/OAuth
  runtime error.
- The macOS host locked before the Settings screen could be navigated for visual
  inspection. Deterministic view-state behavior is compiled and covered, but the
  final interactive Settings pass remains to be repeated when the host is
  unlocked.

No real tracker authorization or mutation was performed during the initial
implementation validation. Dedicated test accounts were authorized and exercised
later as documented in
`Integration/TRACKER_WORKSTREAMS_01_03_LIVE_VALIDATION.md`. No archive, export,
TestFlight upload, or build-number change was performed.
