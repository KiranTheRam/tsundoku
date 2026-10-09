# Tracker mapping Save feedback — build 99

## Change

Saving a tracker link can wait for a live content-server snapshot and tracker
reconciliation. The mapping sheet previously gave no visible feedback during
that wait and stayed open after a successful save. It now shows a centered
`Saving link…` progress indicator and a toolbar spinner, disables competing
actions while saving, and dismisses on success. A failed save keeps the sheet
open with its existing error alert. The normal completion notice still explains
whether the link was ready, deferred, or saved for review without overwriting
remote progress. When the mapping sheet was opened from Match Review, that
parent screen now retains the specific review result after the sheet closes.

## Verification

- The complete configured iPhone suite passed 325 tests, zero failures, and
  two credential-gated skips.
- Generic Release simulator build completed without diagnostics.
- The signed archive and separate local App Store export passed IPA integrity,
  app and widget signature checks, matching 1.1/99 versions, production push,
  CloudKit, TestFlight, and App Group entitlements, disabled debug entitlement,
  matching app/dSYM UUIDs, and private-file checks.
- Signed final-source Debug builds launched on the preserved iPhone and iPad
  simulators. The host exposed no simulator UI controls for an interactive
  mapping-sheet check.
- No live tracker or content-server progress was changed for this UI fix.

## Distribution

App Store Connect reported `Upload succeeded` at 08:58 EDT on 2026-10-05 and
began processing version 1.1 build 99. Processing does not confirm TestFlight
installation availability. No App Store release was submitted.
