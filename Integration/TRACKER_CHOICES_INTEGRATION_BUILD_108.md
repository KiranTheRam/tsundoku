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

Version 1.1/build 108 is being prepared for TestFlight. Upload is not yet confirmed.
