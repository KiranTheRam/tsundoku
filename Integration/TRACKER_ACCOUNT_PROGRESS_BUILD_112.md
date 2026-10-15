# Tracker account progress — build 112

Date: 2026-10-15
Branch: `codex/tracker-account-progress-fixes`
Baseline: Forgejo main `37eb93f`
Version/build: 1.1 (112)

## Behavior

AniList entry reads now use `Media(id:) { mediaListEntry }` so reconciliation
reads the authenticated account. The old media-only `MediaList` filter could
return another user's progress. A missing personal entry remains distinct from
missing media or a mismatched identity. The credential-gated live harness uses
the same account-scoped lookup for baseline and restoration readback.

Saving an unchanged active mapping preserves the accepted conflict decision,
queued mutation identity/fingerprint and retry deadline. It does not consult an
older remote comparison or discard queued work. The guard uses the newest
complete authoritative link. Actual changes to identity, rule, totals or future
exclusion policy still reconcile, as do paused and review-required links. The
newer attention UI, background resolver and automatic file mapping are retained.
No older branch UI, build settings or mixed-mapping implementation was merged.

## Validation

- Focused tracker payload suite: 19 passed, zero failed.
- Full signed iPhone suite: 419 passed, zero failed, two expected credential-gated
  skips (one parameterized test produces an additional passing test run).
- Regression cases cover authenticated reads, absent/mismatched media, acknowledged
  and pending progress after unchanged Save, and changed identity/rule/totals/
  exclusion settings plus paused/review links.
- Generic Release simulator analysis completed without diagnostics.
- Final-source signed Debug builds launched successfully at Add Server on
  iPhone 18 Pro `D2079E03-56FB-4786-BA60-7F8D0DA9DBBB` and iPad
  `D7757C4C-B2F1-45FC-B4EE-BBA0F3491319`; runtime UI snapshots verified both.
  No navigation or reader layout was changed. No simulator was erased or account
  disconnected. No live tracker mutation harness was enabled and no live provider
  or tracker progress was deliberately changed.

## Distribution

The signed archive `Build/Tsundoku-112.xcarchive` and separate local App Store
export passed ZIP integrity, Apple Distribution app/widget signatures,
production push/CloudKit/TestFlight/App Group entitlements, disabled debug
entitlement, matching version/build and dSYM UUIDs, raster icons, encryption
declaration and private-file checks. Continued-processing identifiers and the
processing background mode remain present. Export options omit
`testFlightInternalTestingOnly`.

App Store Connect reported **Upload succeeded** at **10:33:31 EDT on
2026-10-15** for version 1.1/build 112 and began processing. Completed processing
and tester installation availability were not independently verified. No public
App Store release was performed.
