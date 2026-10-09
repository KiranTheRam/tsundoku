# Soft top scroll edge — build 93

## Issue

When content scrolled beneath the top navigation bar, the automatic iOS 26
scroll-edge treatment ended in a hard horizontal cutoff. The issue was visible
on Library beneath its centered Series/Collections/Readlists control and also
affected the rest of the app's scrolling navigation surfaces.

## Resolution

`RootView` now applies SwiftUI's native top `ScrollEdgeEffectStyle.soft` above
both root navigation branches. The modifier configures descendant scroll views,
so the app receives one consistent progressive blur across Home, Library,
Search, Downloads, Settings, pushed screens, and the Add Server flow. It does
not add a fixed overlay, guess navigation-bar heights, or alter the reader.

## Validation

- Focused app-tab and Library scope-picker coverage: 3 passed, zero failed.
- The first complete run passed 320 tests and hit the repository's documented
  offscreen WebKit timing failure in
  `testRenderReadinessWaitsForRestorationAndLayoutWithoutFixedDelay`; that test
  passed alone. The final complete configured-iPhone suite then passed 321 tests
  with zero failures and two expected credential-gated skips.
- A signed Debug build launched on the preserved iPhone simulator. On the
  scrolled Library screen, covers continued beneath the centered segmented
  control and the top blur transitioned progressively without the prior hard
  seam. No reader was opened and no provider or tracker state changed.
- The final source also built and launched on the preserved 13-inch iPad
  simulator at Add Server with its native layout intact.
- Fresh generic Release simulator analysis completed without diagnostics.
- `Build/Tsundoku-93.xcarchive` and the separate
  `Build/Tsundoku-93-export` App Store export passed IPA ZIP integrity, exported
  app/widget Apple Distribution signature validation, matching version 1.1
  build 93 values, iOS/iPadOS 26.0 deployment, matching executable and dSYM
  UUIDs, production push and CloudKit, TestFlight and shared App Group
  entitlements, disabled `get-task-allow`, raster icons, encryption declaration,
  and private-file checks. The effective export records
  `testFlightInternalTestingOnly = false`.

## Distribution

The verified archive was uploaded with the checked-in `Build/ExportOptions.plist`.
App Store Connect reported `Upload succeeded` at 20:46 EDT on 2026-10-03 and
confirmed that version 1.1 build 93 is processing. Processing is not the same as
TestFlight installation availability. Build 93 was not submitted for App Review
or released to the App Store.
