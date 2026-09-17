# Build 80 performance improvements

Version 1.0 (80), 2026-09-16. Continued today's existing
`review/app-quality-build-79` branch from `a7ee381`. Main remains at `a5e0b3d`;
this branch must not be merged without Ram's instruction.

## Changes

1. **Fewer requests when opening Kavita series.** The detail screen previously
   fetched the series and complete chapter list twice: once for its header and
   again for its books. A combined load now shares those responses, reducing
   the core request count from five to three (40 percent). An initial library
   lookup may still be needed. Header metadata, natural ordering, complete book
   lists, library-specific reading direction, and progress mapping are retained.
   Responses are scoped to one load, so refreshing still fetches fresh progress.
   Komga retains concurrent header loading and complete provider pagination.
2. **Cheaper Kavita date decoding.** UTC fallback date formatters are constructed
   once per decoder instead of once or twice per date field. The ISO parser,
   fallback formats, locale, Gregorian calendar, UTC timezone, and error behavior
   are unchanged. This benefits catalog and chapter responses with many dates.
3. **Less main-thread work restoring recent reading.** History is merged using
   the existing newest-activity and 20-book rules before fetching cached books.
   The database fetch selects those book identities, and only their payloads are
   decoded to recover page counts. Previously every cached book was fetched and
   decoded. Empty history does no book-cache fetch. Cross-server identities,
   missing/corrupt cache fallbacks, history ordering, and mirrored activity remain
   intact. No persistence schema or data migration is required.

## Evidence

| Work | Build 79 | Build 80 |
| --- | --- | --- |
| Core requests per Kavita detail load | 5 | 3 |
| Date decode benchmark, median | 120.99 ms | 34.97 ms |
| Book payloads considered for history restore | Entire catalog | Selected 20 book identities |

The date benchmark used optimized Swift on this Mac, decoding 2,000 strings
split evenly across UTC dates with/without zones and fractional seconds, in five
alternating before/after runs. The result is about 71 percent less decoding time
(3.46 times as fast) for that workload, not a measured whole-app or iPhone speedup.
The request reduction and scoped database query are verified by code and tests;
physical-device launch, scrolling, and battery gains have not been measured.

## Validation

- 45 focused tests passed, zero failures.
- Complete suite: 207 passed, zero failures, one credential-gated live test skipped
  on Xcode 27.0 (27A266a), iOS 26.5 iPhone 17 Pro.
- Five new regression tests cover complete 205-book Kavita details and exact
  request counts; refreshed progress; failure/retry; legacy date compatibility;
  Komga pagination beyond 200 books; and recent-history restoration with duplicate
  history, unrelated cached books, server isolation, and missing/corrupt payloads.
  Several related assertions are grouped in each test.
- Generic Release simulator static analysis completed without diagnostics.
- Signed iPhone simulator checks showed Home covers and Continue Reading; One
  Piece - Digital Colored Comics loaded 99 volumes with metadata, sorted from
  Volume 1 to Volume 99 and back, while Continue Reading stayed on Volume 2.
  Sword Art Online 19: Moon Cradle retained 44 sections and 32-percent progress.
  Sort order was restored to Ascending. No reader pages were opened or turned,
  and no provider progress was changed.
- Signed build installed and launched on the 13-inch iPad simulator. It remains
  at onboarding without a configured server, so live iPad catalog checks were
  unavailable. No navigation or reader layout code changed in this build.
- App Store export passed IPA integrity, app/widget Apple Distribution signature,
  matching build/dSYM UUID, production CloudKit/push, TestFlight/App Group,
  disabled debug entitlement, encryption declaration, private-file and raster
  icon checks.
- Local evidence: `Build/optimization-80`, including test result bundles, build
  and distribution logs, package verification, and benchmark source/results.

## Distribution

Signed archive: `Build/Tsundoku-80.xcarchive`.
App Store Connect reported "Upload succeeded" at 20:11 EDT on 2026-09-16.
The uploaded package is processing for TestFlight; installation availability
remains pending Apple processing. Changes and this report are pushed to the
existing review branch.
No public App Store release or merge to main is requested.

## Suggested TestFlight checks

- Cold launch with your existing settings, pins, and Continue Reading entries.
- Open and refresh a large Kavita series, reverse sorting, then resume normally.
- Browse a Komga series if configured, including books beyond the first 200.
- Confirm cached Home/catalog content remains useful offline.
