# Version 1.1 review fixes — build 88

Branch: `claude/1.1-features`. Marketing version: 1.1. Build: 88. This build
supersedes build 87 for TestFlight testing and keeps its feature set.

## Fixes

- Image-reader page-grid jumps now compare the selected display unit with the
  unit at the reading line. In vertical mode a page that only peeks into the
  viewport scrolls to the top when selected; selecting the page already at the
  reading line leaves the current scroll position alone.
- Bulk Mark read/unread acknowledges each successful provider request before
  starting the next. Komga reports each book; Kavita reports each per-series
  batch. Each confirmed book immediately receives its durable local resume
  checkpoint, while an unconfirmed book keeps its pending reading mutation for
  retry. A partial failure reports how many books changed, clears local history
  for those books, and leaves only unconfirmed books selected for retry.

## Validation

- Focused Kavita, reader-navigation, and progress tests: 50 passed, 0 failed.
- Complete suite on the iOS 26.5 Tsundoku iPhone 17 Pro simulator: 242 passed,
  0 failed, 1 credential-gated skip. A UIKit regression test reproduces a
  partially visible vertical target; a Komga transport test fails the second
  bulk request and verifies the first book's completion plus the remaining
  books' durable pending checkpoints.
- Generic Release simulator static analysis completed without diagnostics.
- The signed archive and local App Store export passed app/widget build-number
  checks, Apple Distribution signature validation, production push and CloudKit
  entitlements, TestFlight and App Group entitlements, disabled debug
  entitlement, app/widget dSYM UUID matching, raster icons, encryption
  declaration, and private-file checks. The export uses
  `Build/ExportOptions-Validate.plist`; the upload uses the checked-in
  `Build/ExportOptions.plist` without `testFlightInternalTestingOnly`.
- Lock Screen and Control Center placement and live iPad reader layout remain
  for TestFlight device testing, as noted for build 87.

## Distribution

App Store Connect reported "Upload succeeded" at 09:23 EDT on 2026-09-28 for
build 88 and began processing the package (`Build/export-88-upload.log`). This
confirms upload, not TestFlight installation availability. Because version 1.1
is a new version train, external TestFlight testers still need Beta App Review.
