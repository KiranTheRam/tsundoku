# Tracker resolution leftovers — build 111

## Behavior

Resolve for me now retries interrupted identity searches that have neither a link
nor a usable candidate. Queries run sequentially through the existing pacing
hook. Only a completed search with no plausible ranked candidate leaves a series
unlinked; a failed search never becomes a no-match decision. Temporary failures
save the original future-exclusions choice and a retry date. Foreground health
checks and the existing retry path resume eligible searches through the
engine-owned worker. Reconnect and permanent-failure cases retain an actionable
explanation. Server-directed rate-limit deadlines persist even before a link
exists, block the rest of that service's batch, and survive relaunch. Forced
scanner refreshes also respect existing retry dates; interrupted legacy records
without a date can be searched again.

Every link consumer involved in resolution, scanning, queue presentation,
manual mapping, summaries and the Keychain mirror uses the same newest complete
saved link decision. A stable persistent-identity tie-break keeps equal-time
selection independent of fetch order. Older duplicate rows do not contribute
rules, pause flags or metadata to the selected decision. Newer manual mappings,
pauses and the other tracker remain intact. Manual changes made while connection,
search or metadata requests are in flight prevent the stale operation from
replacing the newer decision, including on request failure.

A fresh, exact complete live provider catalog also reconciles the series' cached
presentation files on a utility executor. Absent stale rows are removed and
live file metadata is refreshed; cache rows newer than the response are retained.
Incomplete, failed, foreign-series and cache-only snapshots cannot prune the
catalog or authorize tracker publishing. Actual live extras receive explicit
exclusions and are counted in the result. Saved manual values remain preserved.
Progress calculation, remote-conflict pauses and validated acknowledgements still
use complete live snapshots, never the cache.

The final summary says “series checked” and recomputes remaining Needs attention
series from the refreshed projection. Remaining required actions are stated
explicitly. Its optional final count decodes old build-110 checkpoints, and
Resume also processes captured waiting searches with their original choice.
Engine-owned work, off-main preparation/mirroring/checkpoints, continued-processing
support, original batch scope and the existing Resume action are retained.

These fixes cover deterministic reproductions of the reported symptom. They do
not establish which duplicate/cache mismatch, if any, exists on Ram's phone.

## Validation

- Final production-source iPhone suite: **414 passed, zero failures, two expected
  credential-gated skips**. The added cases check final queue categories/counts,
  interrupted and empty searches, transient recovery after relaunch with the
  original exclusions choice, no-link rate limits across restart, authentication
  and permanent failures, both duplicate-link directions, stale versus real live
  extras, incomplete-catalog preservation, old checkpoint decoding, waiting-search
  Resume and a newer manual duplicate arriving during a failed metadata request.
- Three isolated populated iPhone UI scenarios passed: the five-series leftovers
  flow, resolved-series recovery under Skipped, and Accessibility XXXL controls.
  Four iPad scenarios passed: the same leftovers flow, global progress across
  tabs/series/reader/completion, saved-choice Resume and Accessibility XXXL.
- The five-series fixture deliberately combines interrupted matching, an older
  paused duplicate, a newer active link, real extras and a cached-only extra. On
  both devices it changed from five Needs attention series to “No tracker tasks,”
  with “5 series checked · 2 linked · 4 files left unlinked.” Screenshots were
  inspected. This uses synthetic data and fake tracker clients, not device-state
  evidence. These UI runs preceded the final request-race guard; the complete
  final-source suite above includes that guard and its regression.
- Temporary startup hooks were removed before final production tests, Release
  analysis, Debug launches and packaging. The ignored reusable harness remains
  under Build. Final signed Debug apps launched at Add Server on both preserved
  simulators. No simulator was erased or account disconnected. No live tracker
  mutation harness was enabled and no live provider/tracker progress was
  deliberately changed.
- Native continued-processing admission/system Live Activity/lock-screen and
  sustained physical-device background execution remain the documented build-110
  TestFlight validation gap. The simulator's unavailable error is not a device
  verification result.
- The original /Volumes/Samsung 2TB/AI/tsundoku checkout was not edited, switched,
  reset or used for builds. Work continues only on codex/tracker-needs-attention
  in the existing tracker-attention worktree; PR #4 remains unmerged.

## Distribution

The final-source signed archive and separate local App Store export passed ZIP
integrity, Apple Distribution app/widget signatures, production push/CloudKit/
TestFlight/App Group entitlements, disabled debug entitlement, matching app and
widget versions and dSYM UUIDs, raster icons, encryption declaration and private-
file checks. The app retains its continued-processing identifier family and
processing background mode. Temporary fixture entry points are absent from the
production executable. Export options omit testFlightInternalTestingOnly.

Generic Release simulator analysis completed with no diagnostics. App Store
Connect reported “Upload succeeded” at **10:04:24 EDT on October 15, 2026** for
version 1.1/build 111 and began processing. Completed processing and tester
availability were not independently verified. No public App Store release was
performed. The source and handoff are in the existing
[Forgejo PR #4](https://forgejo.ram-home.org/kiran/tsundoku/pulls/4), which remains
open and unmerged.
