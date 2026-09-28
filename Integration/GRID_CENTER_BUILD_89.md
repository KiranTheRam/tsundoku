# Vertical page-grid centering — build 89

Branch: `claude/1.1-features`. Marketing version: 1.1. Build: 89.

## Behavior

- Selecting a manga page from the grid centers that page in the vertical reader,
  including when the selected page already crosses the reading line or only
  peeks into the viewport.
- Slider jumps and initial resume positioning retain their existing vertical
  alignment. Horizontal paged modes are unchanged.

## Validation

- The complete suite on the iOS 26.5 Tsundoku iPhone 17 Pro simulator passed
  243 tests with zero failures and one credential-gated skip. The collection
  view regression checks centering at iPhone and 13-inch iPad viewport sizes;
  the existing partial-visibility jump test still passes.
- Generic Release simulator static analysis completed without diagnostics.
- The signed archive and local App Store export passed IPA integrity,
  Apple Distribution app/widget signatures, version and build numbers,
  production push and CloudKit entitlements, TestFlight and App Group
  entitlements, disabled debug entitlement, matching app/widget dSYM UUIDs,
  raster icons, encryption declaration, and private-file checks.

## Distribution

App Store Connect reported "Upload succeeded" at 09:53 EDT on 2026-09-28 and
began processing build 89 (`Build/export-89-upload.log`). The upload used the
checked-in `Build/ExportOptions.plist` without
`testFlightInternalTestingOnly`. TestFlight installation remains subject to
App Store Connect processing and, for external testing of version 1.1, Beta
App Review.
