# Tracker status, link management, and recovery UX

Date: 2026-10-02
Branch: `claude/1.1-features`
Marketing version/build: 1.1 (90, unchanged)
Distribution: local implementation only; no archive or upload

## Scope

This implements `anilist updates/05-tracker-status-and-recovery-ux.md` on top
of tracker workstreams 01–04. Tracker health, queued work, per-series link
state, and recovery actions are now understandable without weakening the
authoritative-provider and reconciliation gates established by the earlier
workstreams.

Kavita and Komga remain the source of truth for reading progress. Tracker
outages, expired authorization, rate limits, validation failures, and discarded
tracker mutations do not block content browsing or content-server checkpoint
writes.

## Verified connection health

- Each service now exposes a typed state: not configured, signed out, checking,
  connecting, connected with verified identity/time, reconnect required,
  temporarily unavailable with the last identity, or rate limited with a retry
  time.
- Health is verified after OAuth, on foreground with a five-minute throttle,
  and before a queued flush when the previous check is stale. Authentication,
  rate-limit, and transient request failures update the same state model.
- AniList expiry or revocation becomes reconnect-required. MyAnimeList retains
  the existing single-flight refresh and token rotation before requiring a new
  connection. Offline and service failures preserve credentials, links, and
  queued mutations.
- A successful health check persists the verified account session and last
  check time. A failed check retains the last known identity so an outage is
  never presented as a sign-out.

## Settings and recovery

- Each tracker card shows service identity, verified account, concise state,
  last successful check, linked/pending/review counts, and one primary Connect,
  Reconnect, Retry, Manage, or Details action.
- Review counts open a service-filtered queue. Mapping review keeps its direct
  link editor route.
- Sync activity resolves queued mutations through local links and cached series
  to show human titles and intended chapter/volume progress. Deleted or missing
  series degrade safely without an active navigation link.
- Retryable rows offer Retry now; authentication failures offer Reconnect.
  Support diagnostics contain service/link/media/attempt/category metadata but
  no tokens, raw OAuth callbacks, GraphQL bodies, HTML, or provider response
  bodies. Discard is confirmation-gated and explains that only the queued
  tracker update is removed.
- Background successes stay silent. Explicit connect, retry, link, unlink, and
  failure actions use the tracker toast independently of the existing
  content-server progress toast.

## Series link management

- Series detail now has a text-and-symbol tracker badge for not linked, healthy,
  pending, needs review, reconnect required, and failed states. Reconnect states
  open the affected service directly.
- The action menu says **Link trackers…** or **Manage tracker links…** according
  to local state. The link sheet shows each service's remote title, media ID,
  progress rule, reconciliation state, and in-place connection recovery.
- Per-service unlink requires confirmation naming the service and consequence.
  It removes only the exact server/series/service link, that link's queued
  mutations, and its local matching record; the other tracker link, account,
  other series, and content-server progress remain intact.
- Unlink never calls a tracker client and therefore never sends a final zero,
  unread, delete, or reset. Relinking clears the local suppression marker and
  re-enters the normal live-snapshot and remote-reconciliation path.
- An in-memory unlink tombstone rejects an older synchronized link snapshot
  during an overlapping Keychain save. A genuinely newer cross-device relink
  clears that tombstone, keeping removal durable without making it irreversible.

## Accessibility and layout

- Connection state, series badges, pending rows, and actions always include text
  and symbols rather than relying on color.
- Series badges expose a combined VoiceOver label and useful state value.
- Account cards deliberately switch counts, identity details, and actions to a
  vertical layout at accessibility text sizes. This was added after the first
  compact-iPhone XXXL pass revealed narrow multi-line count columns.
- The implementation uses the existing semantic surfaces and leaves reader UI,
  the native bottom tab bar, and the centered iPad Library picker unchanged.

## Automated validation

- The focused tracker suite passed 81 tests with zero failures. This includes
  the 71 workstream 01–04 tests plus ten new status/recovery tests.
- New coverage exercises every connection presentation, foreground throttling,
  offline/rate-limited/revoked/restored transitions, preserved identity,
  delayed synchronized-Keychain credential discovery after the health throttle,
  rejection of an older cross-device snapshot after unlink,
  title resolution and missing-series fallback, failure-specific action
  availability, per-service unlink isolation with zero remote calls, badge text
  and accessibility values, silent background success, explicit retry toast,
  and old persisted link rendering.
- Existing AniList/MAL safety fixtures now answer the required identity check
  before stale queued writes. All 15 sync-safety tests pass, including semantic
  acknowledgement, validation failure, transient failure, and coalescing cases.
- The final complete iPad simulator suite passed 314 tests, failed zero, and
  skipped the one expected credential-gated live Kavita test. The repository's
  documented offscreen WebKit restoration test failed in the preceding run,
  then passed alone and in the complete rerun without a source change.
- Generic Release simulator analysis completed with exit status zero and no
  diagnostics. `git diff --check` is clean.

## Simulator validation

Configured iOS 26.5 simulators:

- iPhone 17 Pro: `01462DD3-FC6E-442E-A27D-4FDC23075B13`
- 13-inch iPad: `56AFE8F8-7D33-4A2C-B600-EEF0CA2E75C7`

The iPhone build installed over the existing app without resetting its data or
Keychain. Both verified tracker identities remained connected, Home remained
populated, and the account cards showed live linked/review counts. Direct
navigation reached the AniList-filtered review queue and AniList account screen;
Disconnect was not used. The compact layout was checked at Accessibility XXXL,
then restored to Large.

The iPad checked signed-out cards and deterministic offline,
reconnect-required, connected-with-pending, and review-count fixtures. The
pending row exposed a human title, retry action, redacted diagnostics action,
and confirmation-gated discard action. The context menu was inspected without
discarding data. VoiceOver accessibility output named every state, count, and
action. The same screen was checked at Accessibility XXXL and restored to Large.

All temporary Debug-only validation routes and state/count fixtures were
removed. Their absence was verified before rebuilding and reinstalling the
final source. The final iPhone launched at populated Home and the final iPad
launched at Add Server. No reader was opened, no provider checkpoint changed,
no link was removed, no OAuth session was disconnected, and no tracker mutation
was sent. Real end-to-end tracker mutation/readback remains workstream 06.

## Distribution status

Build 90 remains unchanged. The final app builds are local simulator Debug
builds only. Nothing was archived, exported, uploaded to TestFlight, submitted
to App Store Connect, or released.
