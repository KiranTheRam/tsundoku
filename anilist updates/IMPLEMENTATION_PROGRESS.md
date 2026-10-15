# Tracker implementation progress

Updated: 2026-10-15
Branch: `codex/streamline-tracker-navigation`
Implementation baseline: Forgejo main `958241e`
Current version/build: 1.1 (113)

## Streamlined tracker navigation — build 113

Accounts and the attention queue share one page; series actions appear directly,
and the mapping editor includes a searchable automatic file list. The deepest
route is reduced from 10 to 7 transitions; the direct manual-search task from 9
to 6. Existing tracker behavior and conflict gates remain. Final production tests
passed 419 with zero failures and two gated skips after the known WebKit timing
retry. Release analysis, populated iPhone/iPad/XXXL UI checks, signed final Debug
launches and distribution verification passed. App Store Connect accepted build
113 at 19:24:31 EDT on 2026-10-15 and began processing; tester availability is
unverified. See
`Integration/TRACKER_NAVIGATION_BUILD_113.md` for paths and screenshots.

## Account-scoped progress and unchanged saves — build 112

Selectively ports the remaining correctness fixes from build 97. AniList entry
reads use authenticated mediaListEntry in production and the gated live harness.
Saving an unchanged active mapping keeps accepted progress and pending retry
identity/fingerprint/deadline. Actual mapping, identity, totals and exclusion
changes, paused links and review links still reconcile normally. The final
signed iPhone suite passed 419 tests with zero failures and two gated skips;
Release analysis was clean and signed Debug launches reached Add Server on both
current simulators. The signed archive/local export passed distribution checks.
App Store Connect reported Upload succeeded at 10:33:31 EDT on 2026-10-15 and
began processing build 112; tester availability is unverified. See
`Integration/TRACKER_ACCOUNT_PROGRESS_BUILD_112.md`.

## Resolver leftovers — build 111

Interrupted matching retries with pacing, preserved cooldowns and the original
exclusion choice, including after relaunch. Resolution and presentation select
the same newest duplicate link. Complete live catalogs reconcile stale cached
files without treating cache/partial data as publishing authority. Manual
mappings, newer decisions and progress-conflict pauses are preserved; summaries
say series checked and count remaining attention. Final-source iPhone tests
passed 414 with zero failures and two gated skips. Three isolated iPhone and four
iPad UI scenarios passed, including a five-series queue-to-empty flow, global
progress, XXXL and saved-choice Resume. Final Release analysis, signed Debug
launches and signed archive/export checks passed. App Store Connect accepted
build 111 at 10:04:24 EDT on 2026-10-15 and began processing. Tester availability
is unverified; PR #4 remains open and unmerged. See
`Integration/TRACKER_RESOLUTION_LEFTOVERS_BUILD_111.md`.

## Background resolution and durable resumption — build 110

User-started batches request iOS 26 continued processing with system progress,
expiration/cancellation and finite UIKit fallback. The engine owns the worker;
remaining service targets and original choices are checkpointed off the UI actor.
Interrupted batches use the existing Resume resolving action, preserving scope
and completed work. Final-source tests passed 402 with zero failures and two gated
skips. All 13 existing phone UI scenarios plus background fallback and Resume
passed; five focused iPad scenarios passed. Simulator native admission returns
Apple's documented unavailable error, so sustained native background execution,
system Live Activity and lock-screen behavior need physical-device validation.
Release analysis, final Debug launches and signed distribution checks passed.
App Store Connect accepted build 110 at 09:26:03 EDT on 2026-10-15 and began
processing. See `Integration/TRACKER_BACKGROUND_RESOLUTION_BUILD_110.md`.

## Responsive resolution and global progress — build 109

A compact indicator follows resolution across tabs and series pages, hides in the
reader, and disappears at completion. Scoped background catalog preparation,
coalesced presentation snapshots, ordered off-main link encoding and narrower
reads reduce UI work while preserving request pacing and sync safety. A focused
12,000-file simulator preparation workload reduced the maximum main-actor
heartbeat gap from 243.8 to 12.0 ms; this is not a physical-device FPS measure.
Final-source tests passed 396 with zero failures and two gated skips; all 13 UI
scenarios passed on each device, including reader hiding/completion and XXXL.
Release analysis and signed archive/export checks passed. Final-source Debug apps
launched on both simulators. App Store Connect accepted build 109 at 08:37:39 EDT
on 2026-10-15 and began processing. Forgejo PR #4 includes these changes. See
`Integration/TRACKER_RESOLUTION_RESPONSIVENESS_BUILD_109.md`.

## Combined tracker choices — build 108

Build 103's uncommitted exception ordering, searchable bounded progress choices,
metadata refresh and review navigation are integrated with the unified attention
queue, conservative resolution and compact management UI. The original checkout
is preserved. Final tests passed 391 with zero failures and two gated skips; all
11 UI scenarios passed per device. Release analysis is clean and final-source
Debug apps launched on both simulators. Signed distribution checks passed;
App Store Connect reported Upload succeeded at 19:25:30 EDT on 2026-10-14 and
began processing build 108. Forgejo PR #4 includes the combined changes; see `Integration/TRACKER_CHOICES_INTEGRATION_BUILD_108.md`.

## Tracker management UI — build 107

All five simplification recommendations are implemented: tappable account cards,
one filtered queue, collapsed Waiting/Skipped, one series summary and primary
Resolve path, and secondary More/Advanced controls. Tracker-specific mapping
values are preserved. Final-source tests passed 386 with zero failures and two
gated skips; eight populated UI scenarios passed per device including XXXL.
Release analysis and signed distribution checks passed. App Store Connect
reported Upload succeeded at 18:23:00 EDT on 2026-10-14 and began processing
build 107. The branch is pushed to Forgejo. See
`Integration/TRACKER_MANAGEMENT_UI_BUILD_107.md`.

## Resolve tracker tasks for me — build 106

Scoped, single-flight resolution selects plausible candidates, excludes uncertain
files, preserves manual values, and pauses unsafe progress sync without changing
the remote entry. Future-exclusion preferences, reversible pauses and deferred
metadata/reconciliation mirror with the link. Cooldowns survive restart; waiting
work resumes through eligible refresh/retry paths. Final-source tests passed
385 with zero failures and two gated skips; populated iPhone/iPad and largest-
text checks passed. Release analysis and signed archive/export checks passed.
App Store Connect reported Upload succeeded at 17:49:17 EDT on 2026-10-14 and
began processing build 106. The branch is pushed to Forgejo. UI simplification
ideas are recorded in `Integration/TRACKER_RESOLVE_FOR_ME_BUILD_106.md`.

## Settings actions and retry feedback — build 105

Tracker cards use native full-width action rows and live attention counts, with
series deduplicated across services. Content-server Retry All now exposes busy,
processed/total, completion and paused states; it runs a single paced batch and
persists server-directed cooldowns. The final suite passed 364 tests with two
expected gated skips; populated phone/tablet and large-text checks passed.
Release analysis and signed archive/export checks passed. App Store Connect
reported Upload succeeded at 11:54:22 EDT on 2026-10-14 and began TestFlight
processing version 1.1/build 105. The branch is pushed to Forgejo. See
`Integration/SETTINGS_RETRY_BUILD_105.md`.

## Unified tracker attention — build 104

One Needs attention destination groups identity, mapping/file exceptions,
progress conflicts, and queued/failed updates by local series, with both
trackers visible together. Account shortcuts retain service filtering. Manual
progress-conflict links can be resolved without a scanner record, retaining
existing live-snapshot and no-write gates. The final iPhone suite passed 357
tests with two credential-gated skips; populated standard and Accessibility XXXL
UI flows passed on iPhone and iPad. Release analysis is clean. The signed archive
and local export passed distribution checks. App Store Connect reported Upload
succeeded at 10:50:20 EDT on 2026-10-14; TestFlight processing follows acceptance.
See `Integration/TRACKER_ATTENTION_BUILD_104.md`.

## Exception choices and navigation — build 103

Unmatched files appear first. Known tracker totals supply searchable chapter and
volume choices; exact-ID read-only lookups refresh metadata and unknown totals
remain explicit. Account and Review now have separate explicit routes after a
populated check reproduced both NavigationLinks firing from the same list row.
Review lists/details offer Open Series. The final iPhone suite passed 351 tests
with zero failures and two credential-gated skips. In-memory iPhone/iPad UI
checks and populated iPhone account/review checks passed. Release analysis and
distribution verification passed. App Store Connect accepted build 103 at 19:11
EDT on 2026-10-05 and began processing it. Workstream 06 was not enabled. See
`Integration/TRACKER_EXCEPTION_NAVIGATION_BUILD_103.md`.

## Mapping UX follow-up — build 102

New series links now default to automatic chapter/volume file-number detection,
including mixed catalogs. Users edit only exceptions or explicitly exclude a
file. Schema-three automatic rules persist sparse overrides and exclusions;
existing custom values and schema-two rule encodings are preserved. New files
are evaluated automatically from every complete live snapshot. The final suite
passed 346 tests with zero failures and two credential-gated skips, Release
analysis was clean, and in-memory exception flows passed on iPhone and iPad.
App Store Connect accepted build 102 at 14:50 EDT on 2026-10-05 and began
processing it. Workstream 06 remains approval-gated and was not enabled. See
`Integration/AUTOMATIC_TRACKER_MAPPING_BUILD_102.md`.

## Continue here

Workstreams 01–05 are implemented. Workstream 06 now has a credential-gated,
test-target-only live harness and has passed its deterministic preconditions,
but no live run has been authorized. Read root `AGENTS.md`, then continue
`06-live-end-to-end-validation.md` only after Ram explicitly approves the
sacrificial AniList media ID, MyAnimeList media ID, corresponding Kavita
series/book IDs, and target changes. The six numbered briefs remain the
requirements; this note prevents the next agent from rebuilding completed
foundations.

## Completed

### 01 — Sync safety

- Writes require a complete live provider snapshot; cached/partial catalogs
  cannot publish.
- Initial links read the remote entry. Tracker-ahead or status-conflict cases
  require review and write nothing automatically.
- Typed acknowledgements, stable fingerprints, per-link coalescing, ordered
  in-flight writes, retry classification, and live reconstruction of legacy
  mutations are implemented.

### 02 — OAuth

- AniList implicit OAuth and MAL PKCE support verified identity, expiry/account
  persistence, cancellation-safe callbacks, and single-flight MAL refresh.
- Settings has Connect/Connecting/Connected/Reconnect/Unavailable states,
  advanced client-ID overrides, and link-preserving disconnect.
- Release preflight blocks missing public client IDs without printing values.

### 03 — Automatic matching

- An incremental actor scans only active Kavita Manga libraries, checkpoints
  per service, limits concurrency, resumes, and handles rate limits/retries.
- Deterministic title/metadata scoring auto-links only unambiguous identities.
  Ambiguity, failure, mapping review, and progress conflicts stay in a quiet
  Settings queue with manual search, reversible ignore, and explicit choices.
- Every accepted identity still passes workstream 01 reconciliation.

### 04 — Chapter/volume mapping

- Chapter and volume progress are independently optional through calculation,
  persistence, requests, acknowledgements, and reconciliation. Unknown fields
  are omitted, never sent as zero or copied from the other dimension.
- Version-two rules explicitly support chapter/volume by item number or
  completed count, per-item custom values, and disabled progress.
- Legacy rules migrate only from a complete homogeneous snapshot. Mixed/empty
  catalogs retain identity, enter mapping review, clear unsafe queued work, and
  send nothing.
- Completion, totals, gaps/specials, partial volumes, unread zeroes, mapping
  changes, and disabled links are conservative. UI previews name the dimension
  that remains unchanged.

### 05 — Status and recovery UX

- Per-service connection state is health-verified and distinguishes signed out,
  checking, connected identity/time, reconnect required, temporary outage, rate
  limit, and unavailable configuration. Foreground and pre-flush checks are
  throttled; outages preserve the last identity, links, and queued work.
- Settings account cards expose account state and linked/pending/review counts.
  Sync activity uses series titles, safe fallback, direct retry/reconnect/review
  routes, redacted diagnostics, and precise confirmation-gated discard.
- Series detail has accessible link-state badges plus direct Link/Manage and
  per-service recovery. Per-service unlink removes only that local relationship
  and queue, preserves the other tracker/account/content progress, and sends no
  remote mutation.
- Explicit tracker actions use toasts; background success remains silent.
  Accessibility sizes switch account details, counts, and actions to a readable
  vertical layout.

## Baseline and live state

- Full suite: 314 passed, 0 failed, 1 credential-gated skip. Focused tracker
  suite: 81 passed. Workstream-04 concurrency stress remains 20/20. Release
  analysis: clean.
- Final local Debug 1.1 (90) launched on both configured simulators. No
  tracker-specific archive, export, or TestFlight upload was made.
- iPhone `01462DD3-FC6E-442E-A27D-4FDC23075B13` retains verified AniList/MAL
  test sessions. Do not erase/reset it, change the bundle ID, or disconnect the
  accounts unless the test requires reauthorization.
- iPad: `56AFE8F8-7D33-4A2C-B600-EEF0CA2E75C7`. Use external Derived Data at
  `/Volumes/Samsung 2TB/AI/XcodeDerivedData/Tsundoku`.
- `Config/Personal.xcconfig` is ignored. Never print or commit its values,
  tokens, cookies, callbacks, or Keychain contents.
- Workstreams 01–03 had live OAuth/matching coverage and one explicit AniList
  update. Workstream 04 used live Kavita previews plus stubbed tracker clients;
  real chapter/volume readback remains for 06. No Kavita checkpoint changed.
- Workstream 05 used local deterministic state fixtures plus the retained live
  account identities without sending a tracker mutation. Both simulators were
  restored to Large text and normal production-source launch routes afterward.
- Workstream 06 requires Ram-approved sacrificial tracker entries. Capture full
  baselines, register cleanup before mutation, restore every service, and verify
  restoration by readback.

## Workstream 06 harness status

- `TrackerLiveValidationTests` is skipped by default and requires separate read
  and mutation flags, the exact approval marker, approved tracker/Kavita IDs,
  retained simulator credentials, and an empty pending tracker queue.
- It captures full tracker list metadata plus the selected Kavita checkpoint to
  an atomic simulator-local baseline, logs only redacted hashes/plans, registers
  independent cleanup before mutation, verifies omitted progress dimensions,
  restores missing/existing entries correctly, and writes a restoration receipt
  only after field-level readback succeeds.
- The focused tracker suite passed twice with 84 tests, zero failures, and one
  expected live-harness skip. The complete configured-iPad suite passed 317
  tests with zero failures and two credential-gated skips. Fresh Release
  simulator analysis was clean under Xcode 27.0 (`27A266a`). A signed
  final-source Debug build
  launched on both preserved simulators; the iPhone retained both verified
  accounts with zero pending updates and was returned to Home, while the iPad
  remained at Add Server.
- No live tracker read, tracker mutation, Kavita checkpoint, OAuth session,
  tracker link, matching decision, or queue changed. See
  `Integration/TRACKER_WORKSTREAM_06_LIVE_VALIDATION.md`.

## Workstream 06 guardrails

Use only Ram-approved sacrificial AniList and MyAnimeList entries. Capture and
persist full pre-test remote/local baselines before the first mutation, register
cleanup before each write, read back every acknowledged change, and restore both
services even after partial failure. Re-read all safety and mapping reports;
never weaken complete-live-snapshot, conflict, acknowledgement, or retry gates.
Keep provider checkpoints independent and verify that offline/reconnect/rate-
limited tracker states never block Kavita/Komga reading progress.

Core files: `TrackerSyncEngine.swift`, `TrackerClients.swift`,
`TrackerLibraryScanner.swift`, `ReaderTypes.swift`, `PersistentModels.swift`,
`TrackerSettingsView.swift`, `TrackerLinkView.swift`, `TrackerMatchReviewView.swift`,
and `SeriesDetailView.swift`. Detailed evidence is in the tracker reports under
`Integration/`, ending with `TRACKER_STATUS_AND_RECOVERY_UX.md`.
