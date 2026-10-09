# Tab refresh stability — build 92

## Issue

Returning to Home or Library first rendered cached series in one order and then
moved the existing cards when the live request completed. In Library, cached
records were sorted by display title while Kavita sorted by `sortName`, so a
title such as “The Ancient Magus' Bride” moved from T to A. On Home, cached
provider-progress entries were alphabetical while the live Continue Reading
endpoint was ordered by provider reading activity.

## Resolution

- Series cache payloads now retain Komga `titleSort` and Kavita `sortName`.
- Library uses the same provider-aware title ordering for cached and live pages,
  with a leading-article fallback for cache records written by older builds.
- Home retains the last provider Continue Reading identity order per server.
- Background Continue Reading refreshes update existing card values and
  membership without moving cards that are already visible; newly discovered
  cards append in provider order.

The stored provider order is device-local cache state. It does not alter server
progress, CloudKit state, history, or tracker state.

## Validation

- Focused DTO, cache, and Home policy coverage: 33 passed, zero failed.
- Complete configured-iPhone suite: 321 passed, zero failed, two expected
  credential-gated skips.
- A signed Debug build launched on the preserved iPhone simulator. Repeated
  Home/Library tab switches retained the same visible Continue Reading and Books
  ordering after live refreshes. No reader was opened and runtime logs contained
  no app errors or faults.

- Fresh generic Release simulator analysis completed without diagnostics.
- `Build/Tsundoku-92.xcarchive` and a separate local App Store export passed IPA
  ZIP integrity, archive and exported app/widget signature validation, matching
  version 1.1 build 92 values, iOS/iPadOS 26.0 deployment, matching executable
  and dSYM UUIDs, production push and CloudKit, TestFlight and shared App Group
  entitlements, disabled `get-task-allow`, raster icon, encryption declaration,
  and private-file checks. The export is not internal-testing-only.

## Distribution

The checked-in upload options exported the verified archive without
`testFlightInternalTestingOnly`. App Store Connect reported `Upload succeeded`
at 11:29 EDT on 2026-10-03 and confirmed that version 1.1 build 92 is processing.
Processing is not the same as TestFlight installation availability. Build 92 was
not submitted for App Review or released to the App Store.
