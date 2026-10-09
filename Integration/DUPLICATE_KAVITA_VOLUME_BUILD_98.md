# Kavita volume and synchronization layout fix — build 98

## Cause and change

Kavita's live `Yamada-kun to 7-nin no Majo` detail response contains 28
physical CBZ archives, each represented by two different chapter IDs: a
whole-volume sentinel and a `Chapter 7` row. Tsundoku previously deduplicated
only identical chapter IDs. It therefore showed 56 books, clustered the 28
`Chapter 7` rows at sort position 7, and made later volumes appear missing.
Refreshing repeated the same mapping.

Kavita catalog mapping now collapses chapter rows only when they refer to the
same complete file-path set in the same Kavita volume and at least one row is
a whole-volume archive. This keeps distinct chapters and similarly named files
in separate volumes. If a duplicate already has reading progress, its chapter
identity remains the one used for reading and provider write-back; the visible
name and order use the parent volume. Series counts use the resulting visible
books. Reader next/previous navigation follows this same catalog, and a
successful detail refresh removes obsolete duplicate rows from the device's
book cache.

Settings now displays Setup and iCloud metadata statuses as compact text
values aligned with the other synchronization rows.

## Verification

- A read-only live Kavita request confirmed all 28 archive pairs still exist
  on the server and share their full source paths. No Kavita mutation occurred.
- New deterministic tests cover duplicate archive collapse, preservation of
  progress on the alternate chapter ID, retention of a genuinely separate
  chapter, corrected series counts, and reader navigation past duplicates.
- The complete configured iPhone suite passed 325 tests, zero failures, and
  two credential-gated skips. Generic Release simulator analysis was clean.
- A signed build 98 Debug app launched on the preserved iPhone simulator with
  its configured Home data. The macOS host was locked during this run, so an
  interactive Settings screenshot was unavailable; the status-row change was
  checked in source and compiled in the launched build.
- The Release archive and separate local App Store export passed IPA ZIP
  integrity, Apple Distribution app/widget signature checks, matching 1.1/98
  versions, production CloudKit and push entitlements, TestFlight and App Group
  entitlements, disabled debug entitlement, matching app/dSYM UUIDs, and
  absence of private configuration or credential files.

## Distribution

App Store Connect rejected the first upload attempt at build 95 because
version 1.1 build 97 had already been uploaded. The same validated source was
rearchived as build 98 and its local export passed the distribution checks
above. App Store Connect reported `Upload succeeded` at 08:21 EDT on
2026-10-05 and began processing build 98. Processing does not confirm
TestFlight installation availability. No App Store release was submitted.
