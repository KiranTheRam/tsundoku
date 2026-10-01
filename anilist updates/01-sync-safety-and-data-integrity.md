# 01 — Tracker sync safety and data integrity

Status: implementation brief
Priority: highest; complete this before enabling automatic library matching
Primary systems: AniList, MyAnimeList, tracker mutation queue, Keychain, Kavita catalog cache

## Goal

Make tracker synchronization safe enough to run unattended. A tracker mutation must only be acknowledged after the remote service has accepted it, and Tsundoku must never overwrite remote progress from an empty, partial, stale, or test-created local state.

This file is intentionally standalone. Read the repository-root `AGENTS.md` before working, then inspect the current implementation rather than assuming line numbers remain current.

## Problems to solve

The current implementation has four data-integrity hazards:

1. `TrackerOAuthTests.storesTrackerClientIDsInAppConfiguration` constructs the production `CredentialStore`. `TrackerSyncEngine.setClientID` then writes `anilist-id` and `mal-id` into the synchronizable Keychain. A unit test must never mutate the user's real or cross-device credentials.
2. AniList GraphQL failures can arrive as HTTP 200 responses containing a top-level `errors` array. `AniListClient.update` currently validates HTTP transport status but does not require a successful GraphQL mutation payload. The sync engine can therefore delete a queued mutation that AniList rejected.
3. Restored links can sync before the book catalog for a cached Kavita series is complete. If the `CachedSeriesRecord` exists while its `CachedBookRecord`s do not, calculated progress can be zero and may be pushed outward.
4. Linking a series immediately pushes provider-derived progress without reading the existing AniList or MAL entry. Even when Kavita is the ongoing source of truth, the first write must not silently destroy an existing tracker checkpoint.

`TrackerLinkRecord.lastPushedProgress` exists but is not currently used to prevent duplicate or regressive writes. Incorporate it into the solution rather than leaving another dormant field.

## Required invariants

- Tests never read, write, delete, or synchronize production Keychain items.
- A queued mutation is removed only after the tracker returns a semantically successful response.
- GraphQL `errors` are failures even when the HTTP status is 200.
- No progress is published from an empty or incomplete book snapshot.
- No completion status is published unless the app has an authoritative complete series snapshot.
- Restoring a link from CloudKit/Keychain does not itself authorize an immediate write.
- The first outbound write for a newly linked series reads the current tracker entry first.
- A remote entry that is ahead of Kavita is never silently regressed during initial linking.
- Duplicate unchanged updates are coalesced.
- Failure leaves the mutation queued with useful retry metadata and never blocks Kavita/Komga progress saving.
- Logging and error UI never include access tokens, refresh tokens, authorization codes, client secrets, or Keychain payloads.

## Relevant code to inspect

- `Tsundoku/Security/CredentialStore.swift`
- `Tsundoku/Services/TrackerSyncEngine.swift`
- `Tsundoku/Trackers/TrackerClients.swift`
- `Tsundoku/Trackers/TrackerOAuth.swift`
- `Tsundoku/Persistence/PersistentModels.swift`
- `Tsundoku/Services/CacheStore.swift`
- Kavita series/book loading paths used by `SeriesDetailView`
- `TsundokuTests/TrackerOAuthTests.swift`
- `TsundokuTests/TrackerClientPayloadTests.swift`
- `TsundokuTests/TrackerProgressRuleTests.swift`

## Implementation requirements

### A. Isolate credentials behind an injectable boundary

Introduce a narrow credential-storage abstraction used by tracker OAuth and `TrackerSyncEngine`. It should expose only the operations needed by tracker configuration and tokens, support async/actor-safe access, and preserve the existing production behavior.

Provide:

- a production adapter backed by `CredentialStore`;
- an in-memory test implementation with deterministic values;
- dependency injection into `TrackerSyncEngine` and OAuth collaborators;
- no implicit fallback from a supplied test store to the production singleton.

Convert every tracker test to the in-memory store. Add a regression test proving `setClientID`, token storage, logout, and refresh operate entirely through the injected store. The test must be capable of failing if a production credential method is touched; merely cleaning up real Keychain items afterward is not sufficient.

Do not change the production accessibility or synchronizable policy as part of this work unless a separate migration is justified and tested.

### B. Validate tracker responses semantically

Add typed response envelopes and service errors.

For AniList:

- Decode the top-level GraphQL response.
- Treat any non-empty `errors` array as a failure, regardless of HTTP status.
- Require the expected `SaveMediaListEntry` result and validate its media ID and returned state when available.
- Preserve sanitized error messages and retry classification without exposing request authorization.
- Classify authentication, rate-limit, transient server/network, validation, and permanent request failures.

For MAL:

- Continue validating HTTP status and decoding the update response.
- Require a response that corresponds to the requested media entry.
- Preserve the existing single-flight token refresh behavior for 401 responses.
- Do not retry permanent 4xx validation failures forever.

Change `TrackerClient.update` to return a typed acknowledgement rather than `Void`. `TrackerSyncEngine.flush` should delete the queued mutation only after receiving and validating that acknowledgement.

### C. Define an authoritative progress snapshot

Do not infer catalog completeness from the mere presence of a `CachedSeriesRecord` or a nonempty array. Add an explicit concept such as `TrackerSeriesSnapshot` containing:

- server and series identity;
- ordered eligible books;
- current/completed per-book progress;
- the provider revision or fetch timestamp;
- whether the book list came from a successful live complete-series response;
- enough metadata to distinguish “zero books” from “books not loaded.”

Before publishing for a restored link or a new link, obtain a live authoritative snapshot from the active provider. Cache may be used for UI and offline reading, but an incomplete cache must not initiate an outbound tracker mutation. If offline, defer the mutation until an authoritative snapshot is available.

Keep content-server progress authoritative for normal ongoing sync after the initial-link decision. This guard is about trustworthy inputs, not making the tracker the primary source of reading progress.

### D. Reconcile the existing tracker entry on first link

Extend `TrackerClient` with a typed read operation for one media-list entry. Represent at least:

- no remote entry;
- in-progress/current progress;
- completed;
- chapter and volume fields independently;
- updated timestamp when the service provides one.

Before activating a new link:

1. Fetch a live authoritative Kavita/Komga snapshot.
2. Fetch the existing tracker entry.
3. If no tracker entry exists, create it from the provider snapshot.
4. If both sides agree, activate the link without a redundant write.
5. If the tracker is behind, allow the provider-authoritative write and clearly record the initial reconciliation.
6. If the tracker is ahead or the states materially conflict, do not auto-regress it. Persist a review-required state and let the user explicitly choose the source in the UX introduced by workstream 05.

Do not implement a tracker-to-Kavita import unless the user explicitly selects it and the provider mutation semantics are separately designed. A safe first version may offer “Use Kavita progress” and “Keep unlinked”; it must not pretend to import progress when it cannot.

Automatic matches from workstream 03 must obey the same reconciliation gate. A match can be high confidence while its progress conflict still requires review.

### E. Deduplicate and order writes

Use a stable progress fingerprint, not just an integer chapter count. It should include service, remote media ID, chapter progress, volume progress, status, and the link/rule revision that produced it.

- Coalesce pending mutations for the same service/link to the newest desired state.
- Do not enqueue when the desired fingerprint equals the last acknowledged fingerprint.
- Update `lastPushedProgress` only after a validated acknowledgement. If that field cannot accurately represent chapter/volume/status, replace it with a backward-compatible richer representation and migration.
- Ensure an older retry cannot overwrite a newer mutation.
- Keep exponential backoff and a user-triggered retry path.

## Data migration and compatibility

- Existing tracker links and queued mutations must decode without loss.
- Add defaults for any new persisted fields.
- If the mutation schema changes, migrate old rows deterministically or leave them safely pending for reconstruction from an authoritative snapshot.
- Never interpret a missing new “catalog complete” marker as complete.
- Preserve CloudKit/Keychain link reconciliation, but remove its implicit write side effect.

## Required tests

Add focused tests for at least:

- client IDs, tokens, refresh, and logout using only an in-memory credential store;
- HTTP 200 plus AniList GraphQL `errors` remains queued;
- AniList response without `SaveMediaListEntry` remains queued;
- validated AniList and MAL acknowledgements remove the mutation;
- transient failures back off, permanent failures stop automatic retries but remain visible;
- a cached series with zero cached books never emits a mutation;
- a partially cached multi-volume series never emits a mutation;
- offline restored links do not emit a mutation;
- authoritative zero progress can sync only when the complete live snapshot proves it is real;
- initial link with no remote entry, equal progress, tracker behind, tracker ahead, and completed/current conflict;
- duplicate sync triggers result in one remote update;
- a stale retry cannot overwrite a newer desired state;
- old persisted links and mutations still decode.

Use `URLProtocol` or the project's existing transport seam for deterministic service responses. Do not hit live AniList/MAL in the unit suite.

## Simulator validation

On the configured iPhone simulator with the live Kavita instance:

- launch with populated Home and series detail data;
- verify tracker initialization causes no outbound write when credentials are absent;
- simulate a linked series with book-cache rows withheld and verify no mutation is sent;
- restore the rows or fetch a complete live snapshot and verify the expected mutation is queued once;
- relaunch and verify no duplicate update is sent;
- verify Kavita browsing and progress remain usable during tracker failures.

Do not change live Kavita progress during this validation unless the original value is captured and restored. Do not use a real tracker account here; live tracker validation belongs to workstream 06.

## Definition of done

- All invariants above are enforced in code, not only documented.
- Focused tracker and credential tests pass.
- The complete test suite passes with only documented credential-gated skips.
- Generic Release simulator analysis has no diagnostics introduced by the change.
- The live Kavita simulator checks above pass without tracker or provider data loss.
- Add an `Integration/` note with the exact tests, simulator/device, observed behavior, migrations, and known deferrals.
- Update root `AGENTS.md` if architecture or current snapshot changed.

## Scope boundaries

This workstream does not add one-tap OAuth, background library matching, richer progress mapping, or the final tracker settings UX. It must expose the typed states those later workstreams need. This brief is not authorization to mutate a real AniList/MAL account or upload a build; follow the active user request and root `AGENTS.md` for release authority.
