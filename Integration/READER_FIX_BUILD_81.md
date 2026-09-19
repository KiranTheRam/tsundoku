# Build 81 restored-manga page fix

Version 1.0 (81), 2026-09-17. Continued the existing unmerged
`review/app-quality-build-79` branch. Forgejo `main` remains at `a5e0b3d`; this
branch must not be merged without Ram's instruction.

## Issue and cause

Opening an in-progress vertical manga could leave one of the initially visible
pages at `Loading page… 0%` indefinitely. Closing and reopening the reader often
made that page appear.

The page transfer delegate owned a lazily initialized `URLSession`. Initial
reader positioning creates and cancels several page cells concurrently, so the
first concurrent accesses could race and construct more than one session. Each
session began its task-identifier namespace at `1`, while the delegate's job
table was keyed only by that identifier. One transfer then replaced another
transfer's checked continuation, leaving the displaced visible page suspended
forever. The live runtime reported the matching checked-continuation misuse.

## Fix

- Construct exactly one page-transfer `URLSession` during delegate
  initialization, before concurrent page requests can begin. All page jobs now
  share one unique task-identifier namespace.
- Serialize task start with cancellation. If a cell is already cancelled before
  its URLSession task starts, complete and remove that job directly instead of
  depending on a delegate callback from a never-started task.
- Preserve the existing bounded transfer concurrency, visible-page watchdog and
  retry behavior, compressed/decoded caches, original page bytes, and reader
  preload windows. No storage migration or progress-policy change is involved.

## Validation

- 11 focused reader-preload/transfer tests passed. New coverage creates 24 page
  tasks concurrently and requires unique identifiers, and deterministically
  cancels a transfer before start while requiring its caller to resume.
- Complete suite: 209 passed, zero failed, one credential-gated live test skipped
  on Xcode 27.0 (27A266a), iOS 26.5 iPhone 17 Pro.
- The already-documented offscreen WebKit restoration test failed once in the
  first complete run (208 passed, one failed, one skipped), passed immediately
  in isolation, and passed in the subsequent complete run without a product or
  test change. The intermediate result is retained with the other evidence.
- Generic Release simulator static analysis completed without diagnostics.
- Live iPhone validation reproduced the report exactly on **We Never Learn,
  Volume 11, Page 166 of 197** before the final fix. The runtime showed duplicate
  task identifier `1` and leaked continuations. After the fix, the app was
  terminated, its disposable 189 MB simulator page cache was moved aside, and
  the same saved checkpoint was cold-restored. Page 166 rendered immediately,
  Page 167 began below it, and the runtime log had no continuation misuse. No
  page was turned; closing retained Page 166 and did not change provider progress.
- The signed Debug build also installed and launched on the 13-inch iPad
  simulator. It still has no configured server, so a live iPad manga check was
  unavailable; onboarding rendered successfully. Reader layout/chrome did not
  change.
- Local evidence is retained under `Build/reader-fix-81` (ignored by Git).

## Distribution

The signed archive is retained at `Build/Tsundoku-81.xcarchive`. Its local App
Store export passed IPA integrity, Apple Distribution app/widget signatures,
matching build numbers and dSYM UUIDs, production push and CloudKit,
TestFlight and App Group entitlements, disabled debug entitlement, encryption
declaration, private-file checks, and raster-icon checks. App Store Connect
accepted build 81 and reported `Upload succeeded` at 10:13 EDT on 2026-09-17;
the package is processing for TestFlight. No public App Store release or merge
to `main` is requested.

## Suggested TestFlight check

Open several in-progress manga directly into vertical mode, especially after a
cold launch, and confirm the restored page plus the neighboring page behind it
render without closing and reopening the reader.
