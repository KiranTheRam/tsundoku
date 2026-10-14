# Unified tracker attention — build 104

## Behavior

Settings > AniList & MyAnimeList now has one Needs attention destination.
Each local series appears once, with AniList and MyAnimeList tasks beneath it.
Identity decisions, progress conflicts, mapping problems, unresolved automatic
file mappings, and failed or queued tracker updates share this destination.
Needs attention, Waiting to sync, and Ignored sections count series rather than
individual tracker records. A series with several task types appears in only
its highest-priority section. Account shortcuts filter eligible series by
service while retaining both trackers' context in each series detail.

Tasks open the existing identity review, a focused mapping sheet, a progress
comparison, or retry/reconnect/diagnostics/discard actions. Mapping tasks use
the saved entry and omit title search. Successful decisions update the queried
list immediately. Ignored decisions remain reversible. Updates with a missing
series link retain diagnostics and discard actions in Unassigned updates.
Grouping uses server/series identity, so identically named series stay separate.
Link state supersedes older scanner results. Active automatic rules expose the
actual count of unresolved cached files; this projection never publishes.

Manually created progress-conflict links can now be resolved without requiring
a scanner record. Keep unlinked removes only that service's link and updates,
preserves the remote entry, and records a reversible ignore when the series is
cached. Publishing still requires a complete live content-server snapshot.
The current progress reconciliation choices and tracker payload policy remain.

## Branch and validation

- Branch: codex/tracker-needs-attention, cut from freshly fetched Forgejo main
  at c8d11a8 (version 1.1/build 102).
- The original claude/1.1-features checkout had 14 modified and two untracked
  files. They were reported to Ram and preserved in place; implementation uses
  a separate managed worktree. Ignored signing/OAuth configuration was reused.
- Final production-source iPhone suite: 357 passed, zero failed, two expected
  credential-gated skips. Nine grouping tests and two manual-conflict recovery
  tests were added. The new tests cover distinct identities, server scope,
  scanner/link precedence, file exclusions, waiting/failure classification,
  service filtering, cache loss, service-local unlink, and the live-snapshot gate.
- Populated in-memory XCUITests passed on iPhone 18 Pro and PadSlicer iPad:
  two tests per device, zero failures. Both standard and Accessibility XXXL
  layouts were inspected. Mapping, ignore, progress review, service-local
  unlink, discard confirmation, and resolved-list updates were exercised.
- A standard iPad check exposed the plain button label's narrow tap region.
  Task labels now fill the row before defining their rectangular tap area;
  the final iPhone and iPad checks passed.
- Signed tests initially exposed in-memory stores attempting CloudKit setup.
  In-memory ModelConfigurations now explicitly use cloudKitDatabase: .none.
  Production CloudKit/local store configuration is unchanged.
- Temporary fixture routes and AppState guards were removed before final unit
  validation and distribution. The ignored harness and screenshots are retained
  locally. Final signed Debug builds launched at Add Server on both devices.
- Generic Release simulator analysis completed without diagnostics.
- No live tracker mutation harness was enabled. No live tracker entry, content
  checkpoint, OAuth session, or real link was deliberately changed.

## Distribution

The signed archive and separate local App Store export passed ZIP integrity,
Apple Distribution app/widget signatures, matching 1.1/104 versions and dSYM
UUIDs, production CloudKit/push/TestFlight/App Group entitlements, disabled
debug entitlement, raster icons, encryption declaration, and private-file
checks. Export options allow external TestFlight testing and retain the selected
build number.

App Store Connect reported `Upload succeeded` at 10:50:20 EDT on 2026-10-14.
The upload command completed successfully. Apple processing/install availability
is separate from upload acceptance. No public App Store release was submitted.
The implementation and verification notes are pushed to Forgejo on
`codex/tracker-needs-attention`.

