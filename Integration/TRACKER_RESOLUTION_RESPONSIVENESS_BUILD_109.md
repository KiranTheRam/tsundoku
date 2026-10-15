# Tracker resolution responsiveness — build 109

## Behavior

A compact, passive progress pill above the native tab bar shows preparation and
processed/total series while Resolve for me or Resolve all for me runs. It follows
tab changes and pushed series screens, hides in the reader, returns after closing
the reader if work remains, and disappears at completion. The largest accessibility
text sizes use a shorter visible label with the full VoiceOver description intact.
No additional action or dismissal control is introduced.

## Responsiveness

- Resolution publishes its preparing state before catalog work. A utility task owns
  its own SwiftData context and returns only Sendable presentation values. Reads
  are scoped to the active server/series and decode only referenced series and
  files needed by active mappings.
- Settings and attention screens share a coalesced background projection instead
  of decoding the catalog in their view bodies. Saved local/remote changes refresh
  the projection; progress ticks update small leaf views. Final counts refresh
  before the busy state clears. Old-server results are rejected.
- Empty mutation queues avoid catalog reads; populated queues read only their
  referenced links and series. Series link/status reads are scoped in the store.
- Full link-snapshot JSON encoding runs on a utility actor. Revisioned serialized
  writes prevent an older snapshot from replacing a newer link decision, while
  preserving awaited credential persistence. Non-network resolution loops yield.
- Existing request pacing, persistent cooldowns, conservative candidate/mapping
  choices, complete-live-snapshot gates and remote acknowledgement checks remain.

A focused Debug iPad simulator workload seeded 1,500 unrelated cached series and
12,000 files, then resolved one actionable unmatched series using fake clients.
Before/after preparation elapsed time was 238.3/1.6 ms; the longest 10 ms main-actor
heartbeat gap was 243.8/12.0 ms. This isolates the large-cache preparation path;
it is not a physical-device frame-rate or end-to-end network benchmark. No ETTrace
capture was used. Raw evidence remains in the ignored local build/test artifacts.

## Validation

- Final production-source iPhone suite: 396 passed, zero failures, two expected
  credential-gated skips. Added coverage exercises background projection scope,
  stale-server requests, off-main encoding, ordered snapshot writes and resolution
  with a large unrelated cached catalog.
- All 13 populated isolated UI scenarios passed on both iPhone and iPad: the
  existing 11 tracker management scenarios and two new app-shell scenarios. The latter check tab navigation,
  series opening, hidden progress in the actual reader, restored progress after
  closing, automatic disappearance, and Accessibility XXXL above native tabs.
- Temporary fixture startup/AppState hooks were removed before final production
  testing and packaging. Harnesses use in-memory data and fake clients under
  ignored Build files; no live mutation harness was enabled. Preserved simulators
  were not erased and no account was disconnected or provider checkpoint
  deliberately changed.
- Generic Release simulator analysis completed without diagnostics. Signed
  final-source Debug builds launched at Add Server on both preserved simulators.
- Source commit: `599a32e`; branch `codex/tracker-needs-attention`, based on freshly
  fetched Forgejo main `c8d11a8`, in PR #4. The original checkout's 14 modified and
  two untracked files remain untouched.

## Distribution

The signed archive and separate local App Store export passed ZIP integrity,
Apple Distribution app/widget signatures, production push/CloudKit/TestFlight and
App Group entitlements, disabled debug entitlement, matching versions and dSYM
UUIDs, raster icons, encryption declaration and private-file checks. The export
options omit `testFlightInternalTestingOnly`.

App Store Connect reported "Upload succeeded" at 08:37:39 EDT on 2026-10-15
and began processing version 1.1/build 109. Upload acceptance is confirmed;
completed processing and tester availability were not independently verified.
The source is pushed in [Forgejo PR #4](https://forgejo.ram-home.org/kiran/tsundoku/pulls/4),
which remains open for review. No public App Store release was performed.
