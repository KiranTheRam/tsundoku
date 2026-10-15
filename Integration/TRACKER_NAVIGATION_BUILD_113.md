# Tracker navigation — build 113

Baseline: Forgejo main `958241e` (build 112).
Branch: `codex/streamline-tracker-navigation`.

## Before and after

Count starts on Settings (depth 0). Each pushed page or presented sheet adds one
level. Inline choices, searches, scrolling, external websites and OAuth browser
pages are separate interactions. Repeated backtracking/reopening is excluded;
otherwise navigation length has no finite maximum.

The deepest distinct route includes the optional Open Series detour from match
review, then opening tracker management from the series page:

**Before — 10 transitions:** Settings → Trackers → Needs attention → Series
tracking → Review tracking → Match review → Open Series → Link tracker →
Files and Exceptions → File Exception → Choose Chapter / Choose Volume.

**After — 7 transitions:** Settings → Trackers → Series tracking → Match review
→ Open Series → Link tracker (includes files) → File Exception →
Choose Chapter / Choose Volume.

That removes 3 navigation taps (30%) from the deepest route found by source
navigation audit. The direct manual-search task, reproduced in simulator, avoids
the optional Open Series detour:

**Before — 9 transitions, 10 visible screens including Settings:**

Settings → Trackers → Needs attention → Series tracking → Review tracking →
Match review → Link tracker (manual search sheet) → Files and Exceptions →
File Exception → Choose Chapter / Choose Volume.

**After — 6 transitions, 7 visible screens including Settings:**

Settings → Trackers (accounts and queue) → Series tracking (actions) →
Match review → Link tracker (search and files) → File Exception →
Choose Chapter / Choose Volume.

This removes 3 navigation taps (33%) on the direct manual-search path. Both paths
also require Search, choosing a result, and choosing manual file mapping: 12
versus 9 forward control taps to reach the picker, excluding typing/scrolling.
Selecting a number and saving are additional actions in both versions.

| Task from Settings | Before | After |
| --- | ---: | ---: |
| See attention queue | 2 | 1 |
| See a series' actionable tracker tasks | 4 | 2 |
| Reach a linked file's chapter/volume picker | 8 | 5 |
| Reach picker through manual match search | 9 | 6 |
| Same picker via match review → Open Series detour | 10 | 7 |
| Open account controls | 2 | 2 |

## Changes and retained behavior

- Account cards and the series-grouped attention queue share the Trackers page.
- Series tracking directly shows both trackers' actions and scoped resolution;
  the intermediate Review manually page is removed.
- Automatic mapping files appear in the mapping editor, ordered with unresolved
  files first. A file search supports long catalogs without another page.
- Account/OAuth configuration, filters, rescan, waiting/skipped groups, automatic
  resolution and resume, match candidates/manual search/ignore, conflict choices,
  reconnect/retry/discard/diagnostics, series navigation, custom mapping rules,
  independent dimensions, unknown totals, exclusions and unlink remain available.
- Mapping edits remain drafts until Save. Existing save/reconciliation, account
  scoping, conflict protection, remote acknowledgements and retry behavior remain.

## Validation and distribution

- Final production-source iPad suite: **419 passed, zero failures, two expected
  credential-gated skips** (one parameterized test adds a passing run). The known
  offscreen WebKit readiness timing test initially failed, then passed alone and
  in the complete rerun.
- Release simulator analysis completed without diagnostics.
- Original direct nine-transition route: one populated iPad UI scenario passed,
  including manual search, independent chapter/volume choices and Save.
- Revised UI: three iPad scenarios passed (accounts/filter/resolution, the direct
  mapping flow and Accessibility XXXL). Four iPhone scenarios passed across the
  final runs: accounts/filter/resolution, direct mapping, Accessibility XXXL and
  the seven-transition Open Series detour. Both dimensions retained their values,
  and successful Save dismissed the editor.
- Early UI harness checks were corrected for combined accessibility labels,
  lazy offscreen rows and selecting the sheet's own Back button. A final large-
  text assertion now checks sheet dismissal directly rather than an offscreen
  control on the underlying page. Xcode's stalled diagnostic collection was
  disabled on subsequent runs. These harness corrections did not require further
  app changes.
- Screenshots were inspected on iPhone/iPad, including Accessibility XXXL.
  Temporary in-memory fixture hooks were removed; production-source signed Debug
  apps launched at Add Server on both current simulators. No simulator was erased,
  account disconnected, live mutation harness enabled or real progress changed.
- The archive and separate local export passed ZIP integrity, Apple Distribution
  app/widget signatures, production push/CloudKit/TestFlight/App Group
  entitlements, disabled debug entitlement, version/build and dSYM UUID matching,
  raster icons, encryption declaration and private-file checks. Fixture symbols
  are absent from the production executable. External testing remains enabled:
  export options omit `testFlightInternalTestingOnly`.

App Store Connect reported **Upload succeeded** at **19:24:31 EDT on
October 15, 2026** for version 1.1/build 113 and began processing. Tester
availability is not yet verified. No public App Store release was performed.

## Screenshots

These are synthetic, in-memory fixtures, with no real tracker or provider writes.

| Surface | Before (build 112) | After (build 113) |
| --- | --- | --- |
| Tracker home | [Accounts and another queue link](TrackerNavigation113/before-01-trackers.png) | [Accounts and queue together](TrackerNavigation113/after-01-trackers.png) |
| Series actions | [Separate manual review page](TrackerNavigation113/before-04-manual-review.png) | [Actions on Series tracking](TrackerNavigation113/after-03-series-actions.png) |
| File access | [Separate file list](TrackerNavigation113/before-06-mapping-files.png) | [Files in the editor](TrackerNavigation113/after-06-mapping-files.png) |
| Same final picker | [Before](TrackerNavigation113/before-08-chapter-picker.png) | [After](TrackerNavigation113/after-08-chapter-picker.png) |
