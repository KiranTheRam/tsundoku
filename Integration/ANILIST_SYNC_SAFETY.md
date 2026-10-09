# Tracker sync safety and data integrity

Date: 2026-09-30
Branch: `claude/1.1-features`
Marketing version/build: 1.1 (90, unchanged)
Distribution: local implementation only; not archived or uploaded

## Scope

This implements `anilist updates/01-sync-safety-and-data-integrity.md` without
adding one-tap OAuth, background automatic matching, expanded chapter mapping,
or live tracker-account validation.

## Implementation

- Tracker credentials now use the narrow `TrackerCredentialStoring` boundary.
  Production maps only tracker-related kinds to `CredentialStore`; tests and
  unit-test `AppState` instances use `InMemoryTrackerCredentialStore` and never
  fall back to Keychain.
- OAuth creation, MAL refresh, tracker clients, and authoritative provider
  snapshots are injectable. Client-ID saves, tokens, refresh, and logout have
  deterministic in-memory coverage.
- AniList decodes GraphQL envelopes, rejects any nonempty top-level `errors`,
  requires `SaveMediaListEntry`, and validates returned media/progress/status.
  MAL validates the requested endpoint's returned progress/status. Both clients
  return typed acknowledgements and typed remote entries.
- Authentication, rate-limit, transient, validation, and permanent failures are
  classified. Secret-bearing values are redacted before errors reach storage or
  UI. Permanent failures remain visible and stop automatic retry; Retry now is
  explicit and can resume them.
- Tracker publishing now requires `TrackerSeriesSnapshot`, created only by a
  successful complete live series response whose book count and identities are
  consistent. Cache-only, empty-unproven, partial, offline, and restore paths do
  not manufacture a publishable snapshot. A provider-confirmed live zero-book
  snapshot remains a valid zero-progress input.
- New links start pending reconciliation. Tsundoku reads the remote list entry
  before activating the link. Missing, equal, and tracker-behind states are
  handled without a redundant or regressive write; tracker-ahead, completed vs
  current, and mixed conflicts persist as review-required and write nothing.
- Desired writes use a stable fingerprint containing link/rule revision,
  service, remote media ID, chapter progress, volume progress, and status.
  One row per link is coalesced. `lastAcknowledgedFingerprint` and the legacy
  `lastPushedProgress` advance only after a validated acknowledgement. Per-link
  serialization ensures an in-flight older state is followed by, and cannot
  finish after, its newer replacement.
- Tracker work is scheduled after and independently of Kavita/Komga progress
  acknowledgement, so tracker reads, failures, and backoff cannot delay content
  progress completion or its UI.

## Compatibility and migration

- `TrackerLinkRecord` adds an optional acknowledged fingerprint, explicit link
  state, and reconciliation payload. Existing records missing this proof migrate
  to pending reconciliation and must pass the live remote-entry gate before
  their next outbound write.
- `TrackerMutationRecord` adds link identity, fingerprint, failure kind, and an
  automatic-retry stop flag, all with defaults. Pre-v2 rows with no fingerprint
  remain visible but are never replayed from their potentially partial cached
  calculation. A later complete live snapshot reconstructs them deterministically.
- Version-1 Keychain link snapshots decode with absent new fields and adopt the
  same pending-reconciliation behavior. Existing CloudKit and Keychain link
  reconciliation remains intact and no longer triggers a restore-time write.

## Validation

Focused tests on iOS 26.5 `Tsundoku iPhone 17 Pro`
`01462DD3-FC6E-442E-A27D-4FDC23075B13`:

- 26 passed, 0 failed.
- Covered injected credential isolation, token save/refresh/logout, HTTP 200
  AniList GraphQL errors, missing mutation payloads, AniList/MAL acknowledgement
  removal, redaction, retry classification and manual retry, partial/empty cache
  guards, offline/restore behavior, authoritative zero, all first-link decisions,
  fingerprints, duplicate coalescing, stale-write ordering, and legacy migration.

Complete `TsundokuTests` suite on the same simulator:

- 260 passed, 0 failed, 1 credential-gated live Kavita test skipped.

Build and analysis:

- Generic Release simulator analysis completed without diagnostics.
- XcodeBuildMCP built, signed, installed, and launched the Debug app on the same
  configured simulator. Home opened with populated Continue Reading and Recently
  Updated rails. Runtime output contained no app or tracker error; the only line
  was the known iOS 26.5 duplicate WebKit accessibility-bundle warning.
- The existing simulator AX issue reported Settings-tab taps as successful while
  leaving Home visible. No temporary production route was added. Cache withholding,
  credential absence, link restore, and outbound request counts were therefore
  validated through deterministic transport/store seams instead of live mutation.
- No real AniList or MyAnimeList account was used during initial implementation
  validation, and no live Kavita progress was changed. Dedicated test-account
  follow-up is documented in
  `Integration/TRACKER_WORKSTREAMS_01_03_LIVE_VALIDATION.md`.

## Known deferrals

- Workstream 05 will provide the final user choice UI for review-required link
  conflicts. This version persists and reports the safe state and never writes it.
- Live AniList/MAL end-to-end validation and token-expiry exercises remain in
  workstream 06.
- No archive, App Store export, TestFlight upload, or build-number increment was
  performed for this implementation-only request.
