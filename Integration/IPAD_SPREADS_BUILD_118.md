# iPad landscape spreads — build 118

Date: 2026-11-07 (America/New_York).
Branch: `codex/ipad-landscape-spreads`, created directly from refreshed Forgejo
main `c45a98ebc5fe1df65ba24bfcac07ef4657536f23`, dated October 29 (nine days old).
Ram explicitly requested commits, simulator/live Kavita checks, and TestFlight.

## Behavior

- Paged EPUB reading supports two text pages side by side on iPad in landscape
  windows at least 700 points wide. Portrait, narrow windows, iPhone, and vertical
  reading retain a single page/column. The saved **Two pages in landscape** option
  defaults on, appears in the layout menu and settings, and is included in
  synchronized preferences and presets. Older settings retain all existing values.
- A tap, swipe, or bottom arrow advances the entire EPUB spread. The final odd
  page has a blank second pane and an exact viewport offset. Chrome labels these
  viewports **Spread X of Y**; Kavita continues to use sections and XPath locators.
- Manga settings expose **Automatic**, **One page**, and **Two pages**. Automatic
  adapts to landscape; the cover-alone preference remains available. RTL pairs
  keep the earlier page on the right. Fitted wide scanned images occupy the whole
  spread. Paired pages show a range in the bottom chrome. Deliberate turns record
  the last chronological displayed page, allowing the final pair to complete in
  either reading direction.
- The existing Duo position-preservation commits are included as prerequisites.
  Rotation and resizing retain page/paragraph identity and never settle progress.
  Final checkpoint feedback belongs to explicit reader Close.
- The released build-117 final calico icon is retained. No screenshot marketing
  compositions or App Store release settings were changed.

## Validation

Xcode 27.1 (27A9275), iOS 27.1 iPhone Duo
`06684FC9-C971-4158-8C68-19CE63841FF3`; live iPadOS 26.5 13-inch iPad
`4707E73A-C82A-4ECB-9627-2EEEC0E1995C`.

- Final complete iPadOS 26.5 suite: **454 passed, zero failures, two
  credential-gated skips** (456 tests; one also has dynamic parameter cases).
- iOS 27.1: two earlier complete runs passed 453/454 tests respectively before
  the final script percentage clamp. Final-source runs encountered existing
  offscreen WebKit load/readiness timing failures. After a simulator restart
  without erasing data, the complete run passed 453 tests with two gated skips;
  only Black-theme loading exceeded its three-second timeout. That test then
  passed alone. The readiness assertion passed in the cold complete run. No
  assertions were removed or timeouts increased. All new spread tests passed.
- New WebKit coverage verifies two-column geometry, per-page margins, five pages
  forming three spreads, forward/backward turns, odd final extent, portrait
  reflow without settling, and single-column phone/portrait/narrow/opt-out/vertical
  layouts. Preference/preset round-trips and old-payload migration are covered.
- Manga tests cover LTR/RTL pairing, covers and odd counts, full-width scans,
  explicit single/vertical behavior, both displayed pages checkpointed at the end,
  and existing resize/restoration behavior.
- The iPadOS 26.5 focused runs exposed an existing offscreen WebKit condition:
  a pre-layout/overscroll offset could produce a script percentage above 1.
  The script now clamps it to 0...1, matching the native event receiver. The
  final complete iPadOS 26.5 suite passed all 454 tests with two gated skips.
  No failing test was disabled or weakened.
- Final-source generic Release simulator analysis passed without diagnostics.
- Signed final-source Debug iPad compilation and launch at populated Home passed.
  The iPhone Duo also launched the signed app and retained its existing EPUB
  session as a single column; its native Device Hub screenshot was inspected
  because the remote automation session timed out. No phone page was turned.
- Live Kavita Dune Messiah section 12 rendered two columns, advanced one whole spread,
  retained the paragraph through rotation, and toggled one/two page layouts.
- Live We Never Learn volume 12 rendered correctly ordered RTL pairs, advanced
  from pages 185–186 to 187–188 via a far-left edge tap, retained page 188 in
  portrait, and returned to the same spread. The One page/Automatic choices were
  exercised and Automatic restored.
- Initial open/rotation left exact server checkpoints unchanged. Deliberate
  EPUB and manga turns were independently acknowledged by Kavita. After closing
  the readers and stopping the app, both original `pageNum`/`bookScrollId` values
  were restored and independently verified; the other 20 baseline book
  checkpoints stayed unchanged. Audit timestamps and local history/statistics
  may reflect testing. No tracker account or tracker mutation was used.
- Full-resolution proof: `Spreads118/epub-landscape.png` and
  `Spreads118/manga-landscape.png`.

## Distribution

Version 1.1/build 118; runtime source commit `9fcc5e4`.

- Signed archive: `Build/Tsundoku-118-final.xcarchive`.
- Separate local App Store export: `Build/Tsundoku-118-local-export`.
- IPA ZIP integrity, absence of private credentials/local configuration, valid
  raster icons, Apple Distribution app/widget signatures, production CloudKit
  and push entitlements, App Group/TestFlight entitlements, disabled debug
  entitlement, app/widget version/build matching, encryption declaration, and
  matching archive dSYM UUIDs all passed. The archived executable includes the
  final landscape option and bounded progress script.
- Both local and upload export configurations omit `testFlightInternalTestingOnly`.
- App Store Connect accepted the upload on 2026-11-07 at **18:31:25 EST**.
  Xcode reported **Uploaded package is processing**, **Upload succeeded**, and
  **EXPORT SUCCEEDED**. Version 1.1/build 118 is uploaded, not merely local;
  TestFlight installation availability/group assignment remains unverified.
- The upload completed despite Xcode warnings about an expired account credential
  and skipped pre-upload validation. The separate signed export checks above
  passed, and Apple's upload service explicitly accepted the package. A future
  signing/upload session may require refreshing the Xcode account.
- No public App Store submission was performed or authorized for this build.

## Subsequent Apple rejection

After the transport-level success, Apple rejected build 118 with ITMS-90186
(version 1.1's pre-release train is closed) and ITMS-90062 (the bundle marketing
version must exceed the approved 1.1). Build 118 did not become a usable
TestFlight build. Version 1.2/build 119 supersedes it; see
`EPUB_COMPLETION_BUILD_119.md`.
