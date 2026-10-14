# Settings actions and paced sync retries — build 105

## Behavior

AniList and MyAnimeList now have separate native Settings cards. Account and
Needs attention use full-width rows, symbols, and chevrons. The previous
capsule/tag appearance is removed. Tracker-specific attention counts and the
combined Library matching count sit beside their chevrons. The combined count
uses the same read-only grouping as the attention list, counts a series once
across both services, and excludes ordinary waiting updates and ignored series.
Counts update after decisions without requiring another scan. Decorative service
symbols keep their size at Accessibility XXXL. Grouping is indexed by series,
and filename detection reuses compiled regexes for the new live count surface.

Settings > Sync Problems > Retry All now shows a disabled busy toolbar action,
a spinner and processed/total progress, followed by cleared and currently queued
counts. Missing connections show an explanation; the action requires queued
work for the active content server. A repeated tap cannot start another batch.
Retries process one checkpoint at a time with a one-second pause between items.
They use the latest pending checkpoint and preserve other servers' queues.
Device reset invalidates an older batch without touching later reading.

Retry All targets Komga/Kavita checkpoint synchronization. Tracker writes remain
downstream of content-server acknowledgement and retain their existing guards.
Pacing reduces bursts; it does not guarantee a server will never rate limit.
Both content clients now surface HTTP 429 with Retry-After seconds or HTTP-date
handling and a conservative 60-second fallback. A 429 pauses the entire server's
progress retry queue, ends the manual batch, and retains all pending work. The
cooldown is persisted on device-local pending records and applies to newer
reading checkpoints and future manual or automatic retries. Deferred attempts
are staggered; the UI shows Paused until the cooldown ends. Reader-exit flushes
keep their immediate behavior while respecting server-directed cooldowns.

## Validation

- Continued codex/tracker-needs-attention from build 104; freshly fetched
  Forgejo main remains c8d11a8. The original checkout's 14 modified/two new files
  were preserved. No uncommitted changes were carried into this worktree.
- Final production-source iPhone suite: 364 passed, zero failed, two expected
  credential-gated skips. Six new retry tests and one count test cover pacing,
  partial failure, service scope, single flight, newer checkpoints, reset,
  persisted cooldowns, Komga/Kavita 429 handling, header formats, deduplicated
  counts, and ignored/waiting exclusions. The 25-test focused run also passed
  before the final reset regression was added.
- In-memory iPhone UI suite: four passed, zero failed. In-memory iPad suite:
  three passed; final rate-limit/large-text follow-up: two passed. Checks cover
  separate tappable action rows, distinct account routes, combined/per-service
  counts, an immediate count change after both matches are ignored, busy and
  completion feedback, rate-limit pause across navigation, and Accessibility
  XXXL. Screenshots were inspected in both device appearances.
- Temporary fixture routes, client/account setters, and startup guards were
  removed before final unit checks and distribution. The ignored UI harness is
  retained under Build. Final-source signed Debug apps launched at Add Server
  on both current simulators. No simulator was erased or account disconnected.
- Generic Release simulator analysis completed without diagnostics.
- No live provider or tracker mutation was deliberately enabled. Workstream 06
  remains gated; UI/network fixtures used isolated stores and fake transports.

## Distribution

The signed archive and separate local App Store export passed ZIP integrity,
Apple Distribution app/widget signatures, production push/CloudKit/TestFlight
and App Group entitlements, disabled debug entitlement, matching app/widget
versions and dSYM UUIDs, raster icons, encryption declaration, and private-file
checks. Export options omit testFlightInternalTestingOnly.

App Store Connect reported "Upload succeeded" at 11:54:22 EDT on 2026-10-14
and began processing version 1.1/build 105. This confirms upload acceptance,
not completed processing or availability to testers. The branch is pushed to
Forgejo. No App Store public release was requested or performed.
