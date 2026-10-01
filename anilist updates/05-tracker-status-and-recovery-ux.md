# 05 — Tracker status, link management, and recovery UX

Status: implementation brief
Dependencies: consume the typed errors, connection state, reconciliation state, and optional progress model from workstreams 01–04
Primary systems: Settings, series details, link management, queued-update recovery

## Goal

Make tracker sync understandable without requiring maintenance. Most users should see a quiet connected state and small link indicators. When action is needed, the app should say what happened, what data is safe, and provide a direct fix.

Tracker outages must never make Kavita/Komga content unavailable or interfere with content-server progress writes.

Read the repository-root `AGENTS.md` before implementing this brief. Preserve the established native bottom tab bar and iPad navigation behavior.

## Current behavior

- Connection state is largely inferred from token presence, so an expired/revoked AniList token can still appear Connected.
- A disconnected `TrackerLinkView` can show “Connect AniList in Settings first,” but does not take the user there.
- Pending tracker mutations are shown deep in Settings using raw service/media identifiers.
- Series details have no durable, quickly understandable link state.
- There is no clear per-series unlink operation.
- Errors, pending retries, initial progress conflicts, and ambiguous identity matches are not presented as one coherent recovery system.

## Connection state model

Expose a typed per-service state suitable for both behavior and UI. At minimum:

- `notConfigured`
- `signedOut`
- `checking`
- `connected(accountIdentity, checkedAt)`
- `reconnectRequired(reason)`
- `temporarilyUnavailable(lastKnownIdentity, reason)`
- `rateLimited(lastKnownIdentity, retryAt)`

Do not collapse offline/service outage into signed out. Preserve the last verified identity while making staleness visible.

Actively verify health:

- immediately after OAuth;
- at app foreground with a reasonable throttle;
- before a queued flush when the last check is stale;
- after authentication failures.

AniList expiry/revocation should become reconnect-required. MAL should attempt its safe single-flight refresh before requiring reconnection. Network unavailability should leave links and mutations intact.

## Settings information architecture

Each tracker card should show:

- service name and icon/text mark;
- verified account display name;
- concise state and last successful check;
- primary action: Connect, Reconnect, Retry, or Manage;
- linked-series count;
- pending-update count;
- match-review count from workstream 03.

The normal connected state should be compact. Expand details only when the user asks or when action is required.

Add a user-friendly sync activity section. Resolve queued mutations through local links/cached series so it displays titles, for example:

> One Piece · AniList
> Waiting to update to 6 volumes · retrying when online

Do not lead with remote media IDs. IDs may appear in a diagnostic disclosure for support.

Provide actions appropriate to state:

- `Retry now` for retryable failures;
- `Reconnect` for authentication failures;
- `Review` for ambiguous match, mapping, or initial progress conflict;
- `Discard pending update` only behind confirmation and with a precise consequence;
- `Copy diagnostics` with secrets redacted.

## Series detail behavior

Add a small tracker-link indicator in an existing appropriate metadata/action area. It should communicate:

- not linked;
- linked and healthy;
- pending sync;
- needs review;
- reconnect required;
- last update failed.

Avoid persistent success toasts for silent background sync. This matches the app's established preference for silent in-reader checkpoints. Use a toast for explicit manual retry/link/unlink actions or a failure requiring immediate acknowledgment.

The series action menu should offer:

- `Link trackers…` when no service is linked;
- `Manage tracker links…` when at least one exists;
- per-service link details and rule preview;
- per-service unlink.

### Per-series unlink

Unlinking must:

- identify the exact local server, series, and tracker service;
- explain that it stops future sync but does not delete or reset the AniList/MAL entry;
- remove that service's local/cross-device link only after confirmation;
- cancel or remove only queued mutations belonging to that link;
- preserve links to the other tracker service;
- leave account connection and other series untouched;
- be reversible by linking again.

Do not send a final zero/unread update as part of unlink.

## Direct navigation and recovery

Replace dead-end alerts with actions:

- From a disconnected link sheet, `Connect AniList` should begin the connection flow in place or navigate directly to the relevant Settings card.
- From a series badge with reconnect-required, open that service's recovery action.
- From a pending update, open the affected series when it still exists.
- From a review count, open the exact filtered review queue.

Use stable navigation state rather than posting global notifications or depending on timing. Check iPhone and iPad presentation independently.

## Error language

Translate typed service errors into clear categories:

- “Reconnect AniList to resume syncing.”
- “AniList is temporarily unavailable. Your Kavita progress is saved and this update will retry.”
- “This series needs a chapter/volume rule before it can sync.”
- “Review existing tracker progress before the first update.”

Never imply Kavita progress was lost when only tracker mirroring failed. Never expose raw GraphQL, OAuth, HTML, or server error bodies as the primary message. Keep sanitized technical detail available for diagnostics.

## Accessibility and visual requirements

- Do not rely on color alone for any tracker state.
- All badges/actions need VoiceOver labels and useful values.
- Pending/review counts must work at the largest accessibility text size.
- Use semantic theme colors and existing Tsundoku components.
- Preserve reader neutrality and dark reader chrome; tracker UI should not enter the reading surface.
- Preserve the centered Library segmented control and fixed bottom tab bar on iPad.

## Files to inspect

- `Tsundoku/UI/TrackerSettingsView.swift`
- `Tsundoku/UI/TrackerLinkView.swift`
- `Tsundoku/UI/SeriesDetailView.swift`
- root navigation/tab composition and Settings routing
- `Tsundoku/Services/TrackerSyncEngine.swift`
- `Tsundoku/Persistence/PersistentModels.swift`
- toast/banner/error presentation helpers
- theme and accessibility helpers

## Required tests

Add model/view-model coverage for:

- every connection state and transition;
- expired AniList, refreshed MAL, offline, rate-limited, revoked, and restored states;
- foreground health-check throttling;
- title resolution for pending mutations with a missing-series fallback;
- retry, reconnect, review, and discard action availability;
- unlink removes only the selected link and its queued mutations;
- unlink sends no remote mutation;
- service disconnect preserves links according to the explicit chosen policy;
- direct navigation reaches the correct service/series/review destination;
- silent background success versus explicit-action toasts;
- badge accessibility labels and no color-only status;
- old persisted links continue to render.

Add targeted UI/layout tests for compact iPhone, regular iPad, and largest accessibility text size where project test infrastructure supports them.

## Simulator validation

On the configured iPhone simulator:

- inspect Settings in signed-out, connected, offline, reconnect, pending, and review states using deterministic fixtures;
- navigate from a series directly to Connect/Manage and back;
- unlink one service from a dual-linked series and confirm the other remains;
- retry a pending update and verify success/failure messaging;
- enter and exit the reader while a tracker update is pending and confirm reading is unaffected.

On the 13-inch iPad simulator:

- repeat core navigation and sheet/popover checks;
- confirm the fixed bottom tab bar and centered Library picker are unchanged;
- check large text and VoiceOver labels.

Real account behavior is verified in workstream 06.

## Definition of done

- State shown in UI is derived from verified connection health, not token presence.
- Every actionable failure has a direct recovery route.
- Series links are visible and can be independently removed without remote resets.
- Pending work uses human-readable titles and preserves Kavita availability.
- Accessibility and iPhone/iPad layout checks pass.
- Focused tests, complete suite, and Release analysis pass.
- Add an `Integration/` note and update `AGENTS.md` when complete.

## Scope boundaries

Do not redesign the app's tab/navigation architecture. Do not add social activity, ratings, reviews, or broad tracker-list management. This workstream manages Tsundoku's connection, link, and sync status only.
