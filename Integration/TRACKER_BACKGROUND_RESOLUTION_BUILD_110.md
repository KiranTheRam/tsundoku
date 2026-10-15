# Background tracker resolution — build 110

## Behavior and execution

Resolve for me and Resolve all for me now request iOS 26 continued processing.
The engine owns the worker independently of its calling screen, and the system
lease allows user-started resolution to continue after Home/app switching.
System progress uses processed/total series and completes with the batch. The
existing compact app indicator still follows navigation, hides in the reader,
and disappears at completion.

Each run registers a unique exact identifier in the bundle's permitted
tracker-resolution family. Continued-processing registrations are explicitly
exempt from the launch-time registration rule in Apple's SDK. Submission uses
the immediate/fail strategy; iOS 27's asynchronous submission and the iOS 26
submission path both run off the UI actor. Failure or delayed delivery falls
back to finite UIKit background time rather than blocking foreground work.

A device-local checkpoint captures the original scope, future-exclusions choice,
remaining series/services and unassigned updates, counts and report. It is saved
before execution and after each handled service/series/update. Checkpoint encoding
runs on a utility task; a run identity check rejects stale results before saving.
Completed services and newly arriving tasks are excluded from resumption. Saved
manual values, request pacing, cooldowns, live snapshots, reconciliation and
acknowledgement requirements remain unchanged.

System expiration/cancellation stops the worker and keeps its last checkpoint.
The existing primary action becomes Resume resolving for that same scope, using
the original choices. It survives relaunch. No automatic resubmission overrides
someone cancelling from system UI. A server switch cancels the current run;
finished local decisions remain intact and unfinished work stays scoped to its
original server. A cancellation after the final committed checkpoint does not
leave an empty resume action. Completed batches remove their checkpoint.

## Validation and limits

- Final production-source iPhone suite: 402 passed, zero failures, two expected
  credential-gated skips. The earlier full iPad suite passed 401 before the final
  completion-edge test and off-main checkpoint change. Focused resolution tests
  passed 25 before those final changes; the final complete suite covers all 26.
- Six added tests cover checkpoint-before-admission, early expiration with no
  writes, cancellation of the calling navigation task, partial-service restore
  with the original exclusions choice, captured scope excluding new/reconsidered
  targets, corrupt data, and the final-checkpoint expiration edge.
- Populated iPhone UI coverage passed all 13 previous tracker scenarios plus
  background advancement and saved-choice Resume. The 16-scenario combined run
  completed with 14 passes, one expected native-admission skip and one harness failure from using the
  old Settings label; correcting the harness label and scrolling to the current
  AniList & MyAnimeList row made the Resume scenario pass separately.
- Five focused iPad UI scenarios passed: native account navigation, global
  progress across tabs/series/reader/completion, Accessibility XXXL, background
  advancement and saved-choice Resume. The same harness label correction was
  verified separately on iPad. Screenshots were inspected.
- Both background UI checks pressed Home, left the app alone for 40 seconds,
  then verified more than 20 progress updates occurred while applicationState
  was background. Simulator submission returned BGTaskSchedulerErrorDomain:1
  (unavailable), so these prove the finite fallback and engine behavior only.
  Native continued-processing admission is an explicit simulator skip, not a
  successful device test. Sustained native execution, system Live Activity and
  lock-screen behavior require a physical-device TestFlight check.
- Generic Release simulator analysis completed without diagnostics. Signed
  final-source Debug apps launched at Add Server on both preserved simulators.
  Temporary in-memory fixture hooks and diagnostic overlays were removed before
  final production tests and packaging. No live tracker harness was enabled,
  account disconnected, simulator erased, or provider progress deliberately changed.
- The original checkout's tracked patch remains byte-for-byte unchanged, with
  its 14 modified and two untracked build-103 files retained. Final source commit
  is cc6c556 on codex/tracker-needs-attention in Forgejo PR #4.

Apple references: [continued processing](https://developer.apple.com/documentation/backgroundtasks/performing-long-running-tasks-on-ios-and-ipados),
[simulator unavailability](https://developer.apple.com/documentation/backgroundtasks/bgtaskscheduler/error/code/unavailable).

## Distribution

The final signed archive and separate local App Store export passed ZIP integrity,
Apple Distribution app/widget signatures, production push/CloudKit/TestFlight and
App Group entitlements, disabled debug entitlement, matching versions and dSYM
UUIDs, raster icons, encryption declaration and private-file checks. The exported
app contains the permitted tracker-resolution identifier family and processing
background mode. Export options omit `testFlightInternalTestingOnly`.

App Store Connect reported "Upload succeeded" at 09:26:03 EDT on 2026-10-15
and began processing version 1.1/build 110. Completed processing and tester
availability were not independently verified. The source and handoff notes are
pushed in [Forgejo PR #4](https://forgejo.ram-home.org/kiran/tsundoku/pulls/4),
which remains open for review. No public App Store release was performed.
