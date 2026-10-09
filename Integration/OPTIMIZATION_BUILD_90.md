# Catalog and EPUB download optimizations — build 90

Branch: `claude/1.1-features`. Marketing version: 1.1. Build: 90.

## Changes

- Home now uses Kavita's batch series endpoint for pinned and Continue Reading
  refreshes. A 20-series Continue Reading refresh no longer expands into 60
  per-series header, metadata, and detail requests; it uses one ordered catalog
  request alongside the existing in-progress query. Komga retains concurrent
  single-request lookups because it has no equivalent batch path in this client.
  Batch values retain richer cached summaries, tags, and multi-book counts while
  applying fresh provider identity and in-progress state.
- Home, Library, and shared series-cache writes constrain SwiftData fetches to
  the selected library or requested series identities. Large unrelated catalog
  caches are no longer materialized and decoded for pinned, Want to Read, or
  library-specific loads.
- EPUB downloads account for each completed spine or resource using its file
  size delta. The package is recursively scanned once when a download starts or
  resumes and once at completion, preserving exact size and crash recovery while
  removing a full package walk after every resource.

The broader Series Detail download observation remains unchanged. Narrowing it
cleanly requires a persisted series identifier on download records and a data
migration, while its expected gain is smaller than the changes above.

## Validation

- 81 focused download, Kavita, Home-state, cache, and regression tests passed
  with zero failures.
- The complete suite on the iOS 26.5 Tsundoku iPhone 17 Pro simulator passed
  245 tests with zero failures and one credential-gated skip.
- A regression test verifies the Kavita batch path issues one ordered catalog
  request and does not issue per-series metadata or detail requests.
- The production source built and launched on the configured iOS 26.5 iPhone
  simulator. Home rendered its populated Continue Reading and Recently Updated
  rails, and the captured runtime log contained no errors.
- Generic Release simulator static analysis completed without diagnostics.
- The signed archive and local App Store export passed IPA integrity, Apple
  Distribution app/widget signatures, version and build numbers, production
  push and CloudKit entitlements, TestFlight and App Group entitlements,
  disabled debug entitlement, matching app/widget dSYM UUIDs, raster icons,
  encryption declaration, and private-file checks. The exported package records
  `testFlightInternalTestingOnly = false`.

## Distribution

Signed archive: `Build/Tsundoku-90.xcarchive`. App Store Connect reported
"Upload succeeded" at 09:56 EDT on 2026-09-30 and began processing build 90
(`Build/export-90-upload.log`). The upload used the checked-in
`Build/ExportOptions.plist` without `testFlightInternalTestingOnly`. TestFlight
installation remains subject to App Store Connect processing and, for external
testing of version 1.1, Beta App Review.
