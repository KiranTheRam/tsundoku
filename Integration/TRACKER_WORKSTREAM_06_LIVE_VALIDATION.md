# Tracker workstream 06 live end-to-end validation

Date: 2026-10-02
Branch: `claude/1.1-features`
Source baseline: `731672f` plus the workstream-06 harness commit
Marketing version/build: 1.1 (90, unchanged)
Distribution: local validation only; no archive or upload
Status: live mutation approval required

## Implemented harness

`TrackerLiveValidationTests` is a test-target-only live integration harness. It
adds no production route or runtime backdoor and is skipped by default. A live
run requires all of the following independently:

- `TSUNDOKU_TRACKER_LIVE_READS=1`;
- explicit approved AniList and MyAnimeList media IDs and search queries;
- an explicit Kavita series ID and book ID;
- retained tracker credentials in the configured simulator Keychain;
- live Kavita credentials through the existing ignored test configuration;
- and, before any mutation, `TSUNDOKU_TRACKER_LIVE_MUTATIONS=1` plus the exact
  workstream-06 approval marker enforced by the typed configuration parser.

The harness performs verified account identity and approved-media search before
capturing any baseline. It refuses a mutation run when the device-local tracker
queue is not empty. Its URL sessions use bounded request/resource timeouts and
do not wait indefinitely for connectivity.

Baselines are atomically persisted inside the simulator's Application Support
container, outside the repository. They contain no access token, refresh token,
Auth Key, callback, cookie, or request header. Structured logs contain only step
names, sanitized target dimensions, and short semantic hashes.

The captured state includes:

- AniList entry existence, list/media IDs, status, chapter and volume progress,
  score, repeat count, priority, privacy/visibility, notes, start/completion
  dates, and provider-managed update time;
- MyAnimeList entry existence, status, chapter and volume progress, score,
  reread state/count/value, priority, tags, comments, dates, and
  provider-managed update time;
- the approved live Kavita series and book plus the exact checkpoint, completion
  state, EPUB locator, and series read/in-progress counts.

Provider-managed `updatedAt` values are recorded but excluded from semantic
restoration hashes because any acknowledged provider write necessarily replaces
them. Every user-controlled field is compared by name during cleanup.

## Mutation and cleanup policy

The scheme forwards separate chapter, volume, and status target settings for
each tracker. A mutation run requires a target for both services and allows at
most one progress dimension per service in a run. This makes chapter omission
and volume omission independently observable in the real request/readback path.

Before the first write, the test registers an asynchronous teardown that tries
AniList, MyAnimeList, and Kavita cleanup independently. Each service is also
restored and read back immediately after its own scenario. A missing original
tracker entry is deleted by exact provider list-entry identity; an existing
entry has its progress, status, and provider-managed status dates restored.
MyAnimeList cleanup also restores the remaining user-managed list fields. Kavita
is written only if its live checkpoint differs from baseline. Cleanup is
idempotent, continues to later services after a partial failure, and reports
the names—not values—of any fields that remain different. A successful run
writes a separate restoration receipt containing only semantic hashes.

Production `AniListClient` and `MyAnimeListClient` perform the approved update
and typed acknowledgement. Separate test-only readback clients capture the
broader baselines and verify that an omitted chapter or volume field remained
unchanged.

## Automated validation

Environment and toolchain used:

- Xcode 27.0 (`27A266a`) selected by `xcodebuild`;
- iOS 26.5 iPhone 17 Pro
  `01462DD3-FC6E-442E-A27D-4FDC23075B13`;
- iOS 26.5 13-inch iPad Pro
  `56AFE8F8-7D33-4A2C-B600-EEF0CA2E75C7`;
- Derived Data under
  `/Volumes/Samsung 2TB/AI/XcodeDerivedData/` as required by the handoff.

Results:

- Harness-only suite: 3 deterministic tests passed, 0 failed, and the one live
  test skipped because no live flags were supplied.
- Focused tracker suite: two consecutive passes of 84 passed, 0 failed, and 1
  live-harness skip. This includes the previous 81 tracker tests plus
  configuration gating, semantic hashing, and log-redaction coverage.
- Complete iPad suite: 317 passed, 0 failed, 2 credential-gated skips. The skips
  were the existing Kavita mutation test and the new tracker live test.
- Fresh generic Release simulator analysis completed with exit status zero and
  no diagnostics. The ignored real public tracker client IDs satisfied the
  existing Release preflight without printing their values.
- A signed final-source Debug build installed over both preserved simulators.
  The iPhone launched with populated Home rails; tracker Settings verified both
  retained accounts as connected, both pending counts at zero, and library
  matching idle. Account names were not recorded. The app was returned to Home.
  The iPad launched at its normal Add Server screen. No reader was opened and no
  connection, link, review decision, or checkpoint was changed.
- `git diff --check` passed.

The focused deterministic coverage continues to exercise AniList HTTP 200 with
GraphQL errors, malformed acknowledgements, 401/403, rate limiting, transient
and permanent failures, cancellation, MAL refresh failure, coalescing, and a
stale write racing a newer desired state. Kavita progress remains independent
in those fixtures.

## Live scenario status

No live tracker read or mutation was performed in this workstream-06 run. The
live test returned before opening Keychain or constructing a tracker request
because enablement flags were absent. No Kavita checkpoint, tracker entry,
OAuth session, tracker link, matching decision, or queued mutation changed.

The required live scenarios—real update/readback, independent chapter and
volume payloads, offline queue/retry, expiry/refresh, empty-cache protection,
matching lifecycle, unlink/relink independence, and the final iPhone/iPad UI
pass—remain not executed because Ram has not yet identified and explicitly
approved the sacrificial AniList media ID, MyAnimeList media ID, and
corresponding Kavita series/book IDs and target changes. The workstream brief
forbids substituting an existing linked or searched title.

After those approvals are supplied, run a read-only dry-run first, review its
sanitized plan and baseline hashes, then enable the smallest approved mutations.
Stop at the first unexpected result and require verified cleanup before any
later scenario.

## Distribution status

Build 90 is unchanged. Nothing was archived, exported, uploaded to TestFlight,
submitted to App Store Connect, or released. Workstream 06 explicitly does not
authorize shipping merely because validation passes.
