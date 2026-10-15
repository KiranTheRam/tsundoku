# Tracker management UI — build 107

## Behavior

Implements all five UI simplification recommendations from build 106:

1. Whole account cards open their corresponding account settings. The overview
   keeps one counted Needs attention destination; a tracker filter lives inside
   that queue. Scanning is under More.
2. Waiting to sync and Skipped start collapsed, showing their series counts.
   Changing the tracker filter collapses them again. Filtering categorizes each
   series using the selected tracker while retaining the other tracker's status
   for context.
3. Series rows show one task summary with small per-tracker status indicators.
   The series overview leads with Resolve for me and one Review manually route;
   separate service controls appear in manual review.
4. Manage trackers shows the selected link and progress summary. Change match,
   unlink, account disconnect and update diagnostics/actions live in More menus.
   Advanced mapping controls retain automatic, formula/offset, custom and paused
   mappings. Saved links do not change when a search is dismissed.
5. Fixed-service mapping shows the tracker once in its header, with an automatic
   summary and a visible file-exception route when needed. Mapping type, formula,
   offset and future-exclusion choices start under collapsed Advanced.

Existing resolution, pacing, remote conflict, complete live snapshot and typed
acknowledgement gates are retained. No tracker sync engine or persistence schema
changed in this build.

## Validation

- Continued `codex/tracker-needs-attention`; freshly fetched Forgejo main remains
  `c8d11a8`. The original checkout's 14 modified and two untracked files were
  preserved in place; this managed worktree was clean before this change.
- Final production-source iPhone suite: 386 passed, zero failed, two expected
  credential-gated skips. The added regression covers differing AniList/MAL
  categories while retaining the other tracker's context.
- Eight populated in-memory UI scenarios passed on each device (six together
  and the corrected native-popover dismissal and focused unlink checks separately). These cover the
  single counted queue, distinct account destinations, collapsed quiet sections,
  service filtering, primary resolution/manual review, fixed-service headers,
  saved offsets of 5 and 9 across save/reopen, change-match cancellation, unlink
  confirmation dismissal, immediate new-search access after unlinking a fixed
  mapping, preservation of the other tracker link, and Accessibility XXXL reachability. Screenshots were
  inspected on iPhone in dark appearance and iPad in light appearance.
- Initial UI harness failures came from inherited identifiers on disclosure
  containers, tapping behind native menus, and device-specific popover dismissal.
  Disclosure identifiers now belong to their labels, preserving child IDs;
  the harness uses explicit fresh launches or the visible dismissal region.
- An earlier iPad regression run encountered the documented offscreen WebKit
  restoration timing flake (385 passed, one failed, two skips); that test passed
  alone and the final complete iPhone run passed without a related code change.
- Temporary AppState/startup hooks were removed before final testing, analysis
  and packaging. The isolated fake clients/stores and UI harness remain ignored
  under Build. No live tracker mutation harness, provider checkpoint write,
  account disconnect or simulator erase was enabled.
- Generic Release simulator analysis completed without diagnostics. Final-source
  signed Debug apps launched at Add Server on both preserved simulators.

## Distribution

The final source is committed at `e5b397a`. The signed archive and separate local
App Store export passed ZIP integrity, Apple Distribution app/widget signatures,
production push/CloudKit/TestFlight and App Group entitlements, disabled debug
entitlement, matching versions and dSYM UUIDs, raster icons, encryption declaration
and private-file checks. Export options omit `testFlightInternalTestingOnly`.

App Store Connect reported "Upload succeeded" at 18:23:00 EDT on 2026-10-14
and began processing version 1.1/build 107. Upload acceptance is confirmed;
completed processing and tester availability were not independently verified.
The branch is pushed to Forgejo. No public App Store release was performed.
