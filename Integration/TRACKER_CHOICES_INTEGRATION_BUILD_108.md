# Tracker choices integration — build 108

## Combined behavior

The previous build-103 changes are integrated with builds 104–107's unified
attention queue, conservative resolution, retry pacing and simplified management.
The original checkout is preserved. A snapshot of its uncommitted source was
captured before integration; its build-103 report is retained as a historical
record in `TRACKER_EXCEPTION_NAVIGATION_BUILD_103.md`.

- Files without automatic matches sort first, preserving the original order
  within unresolved and resolved groups. Choosing manual mode never invents a
  Chapter 1 mapping for an unrecognized file.
- Known totals provide searchable, independently selectable chapter and volume
  numbers, zero and unchanged choices. Unknown totals retain manual entry with
  an explicit explanation; saved values outside refreshed bounds remain visible.
- Mapping screens refresh exact-ID tracker metadata, report loading and retry
  failures, retain cached totals if unavailable, and reject stale results after
  selection/service changes. Save and file navigation wait for the lookup.
- Existing build-106 exact-ID clients and their optional protocol contract are
  retained. The new UI-facing metadata read rejects missing/mismatched identities
  and changes no tracker list entry, mapping, queue or provider checkpoint.
- Account navigation keeps build 107's whole cards and explicit destinations.
  The legacy match-review list and individual review retain Open Series routes.
  Mapping formulas, offsets and custom options remain under Advanced; secondary
  actions remain under More.
- The project advances to version 1.1/build 108 rather than restoring build 103's
  old version metadata. Historical and current handoff notes are combined.

## Validation

- Final production-source iPhone suite: 391 passed, zero failed, two expected
  credential-gated skips. Five added tests cover stable ordering, known/unknown
  ranges, read-only exact-ID payloads, mismatched identities and unknown totals.
- All 11 populated in-memory UI scenarios passed on both devices. The iPad suite
  passed together; the iPhone passed 10 together and the review-navigation check
  separately after the harness explicitly selected its intended fixture series.
  Checks cover bounded independent choices, unknown totals, no implicit Chapter
  1, review list/detail series routes, account destinations, filtering, resolution,
  saved offsets, unlink safety and Accessibility XXXL. Screenshots were inspected.
- Temporary startup/AppState fixture hooks were removed before final production
  testing and packaging. The isolated fake clients/stores and harness remain
  ignored under Build. No simulator was erased, account disconnected, live
  mutation harness enabled, or provider checkpoint deliberately changed.
- Generic Release simulator analysis completed without diagnostics. Signed
  final-source Debug apps launched at Add Server on both preserved simulators.
- Freshly fetched Forgejo main remains `c8d11a8`. The original 14 modified and
  two untracked files remain in place; the integrated branch includes their
  behavior and historical documentation while retaining newer code and build
  metadata.

## Distribution

The final source is committed at `1b71ed0` and included in
[Forgejo PR #4](https://forgejo.ram-home.org/kiran/tsundoku/pulls/4). The
signed archive and separate local App Store export passed ZIP integrity, Apple
Distribution app/widget signatures, production push/CloudKit/TestFlight and App
Group entitlements, disabled debug entitlement, matching versions and dSYM UUIDs,
raster icons, encryption declaration and private-file checks. Export options omit
`testFlightInternalTestingOnly`.

App Store Connect reported "Upload succeeded" at 19:25:30 EDT on 2026-10-14
and began processing version 1.1/build 108. Upload acceptance is confirmed;
completed processing and tester availability were not independently verified.
The branch is pushed to Forgejo and PR #4 remains open for review. No public
App Store release was performed.
