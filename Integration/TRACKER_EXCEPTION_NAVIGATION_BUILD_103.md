# Tracker exception choices and navigation — build 103

## Behavior

Files and Exceptions now places files with an unresolved automatic match first,
preserving catalog order within the unresolved and resolved groups. Choosing a
manual exception or explicitly excluding a file moves it back into the resolved
group. Entering manual mode no longer silently assigns Chapter 1 to an unmatched
file.

Known tracker totals now supply searchable chapter and volume choices, with
independent unchanged/zero values. Choices cannot exceed a reported total.
Saved values outside a refreshed range remain visible for correction. Nil/zero
totals show an explicit unknown-total explanation and retain manual entry rather
than inventing a list. The picker identifies the tracker entry and links to its
website. AniList/MAL provide chapter/volume totals, without named individual
chapter, volume, or extra entries; the UI states this limitation.

Opening a selected mapping reads fresh metadata by exact media ID through the
injected tracker client. A mismatched ID is rejected. Failed reads preserve the
last known totals with an inline explanation and retry. Selection/service changes
and canceled requests cannot install stale results or clear a newer loading
state. Mapping navigation and Save wait for the lookup. Reading an entry does
not change a link, queue, tracker list entry, or provider checkpoint.

Settings Account and Review have different purposes, but their previous shared
list row contained two NavigationLinks. A populated iPhone check reproduced an
Account tap pushing both the account screen and Review Matches. The final row
uses independently styled buttons with one explicit navigation destination.
Manage is now named Account. Both trackers' Account and Review routes are retained
and reach only their respective pages. Review lists and review detail screens
now include Open Series, including the no-match and ignored groups.

## Validation

- Generic Release simulator analysis completed without diagnostics.
- Final production-source configured iPhone suite: 351 passed, zero failures,
  two credential-gated skips. Five added tests cover stable unresolved-first
  ordering, known/unknown bounds, read-only metadata requests, exact identity,
  and unknown totals. Existing progress and conflict gates remain covered.
- In-memory fixture XCUITest passed on preserved iPhone and 13-inch iPad
  simulators. It exercised ordering, chapter/volume selection, bounds, unknown
  totals, and both list/detail series routes. Screenshots were visually checked.
  The first iPhone driver attempt tapped an offscreen chapter beneath the native
  search bar; scrolling that choice into view resolved the driver failure.
- A separate populated-iPhone XCUITest confirmed both trackers' Account and
  Review destinations after the shared-row navigation bug was corrected.
  The final app was relaunched at Home. Earlier driver issues involved the
  Settings entry's actual label and the minimized tab bar during cleanup.
- The temporary fixture route and AppState test guard were removed before final
  unit validation and signing. Fixture files and its generated UI test project
  remain only in ignored Build artifacts.
- Signed final-source Debug builds launched at populated iPhone Home and iPad
  Add Server, preserving setup and retained OAuth sessions. No reader was opened,
  no live mutation harness was enabled, and no live link, provider checkpoint,
  or tracker entry was deliberately changed.

## Distribution

The signed archive and separate local App Store export passed ZIP integrity,
Apple Distribution app/widget signatures, production push/CloudKit/TestFlight/
App Group entitlements, disabled debug entitlement, matching 1.1/103 versions
and dSYM UUIDs, raster icons, encryption declaration, and private-file checks.
App Store Connect reported `Upload succeeded` at 19:11 EDT on 2026-10-05 and
began processing version 1.1 build 103. The checked-in export options allow
external TestFlight testing. Processing does not confirm installation
availability. No App Store release was submitted.
