# 06 — Live AniList and MyAnimeList end-to-end validation

Status: implementation and validation brief
Dependencies: run after workstreams 01–05 are implemented and their deterministic suites pass
Primary systems: live tracker accounts, live Kavita, simulator lifecycle, recovery/readback

## Goal

Prove the integration works against real AniList and MyAnimeList accounts without risking the user's real list or Kavita progress. The result must be repeatable, leave both services exactly as they were, and produce an evidence-backed integration report.

This is not permission to use arbitrary account entries. Live tracker authorization and the sacrificial media entries must be explicitly supplied or approved by Ram. Read the repository-root `AGENTS.md` before beginning.

## Safety rules

- Use one explicitly approved sacrificial manga entry per tracker service.
- Before mutation, read and serialize the complete relevant remote entry state: existence, status, chapters, volumes, dates, score, repeat count, and any other field the API update could affect.
- Read and record the corresponding Kavita checkpoint and series state.
- Restore both remote and Kavita state in cleanup, even when a test fails or is cancelled.
- Read back restored state and compare it field-by-field.
- Never bulk-edit a real tracker list.
- Never run against a random search result or a currently read series without approval.
- Never commit, print, paste into Markdown, or attach tokens, refresh tokens, authorization codes, cookies, client secrets, or private credentials.
- Use ignored local configuration/Keychain for credentials. Redact request headers and callback URLs from logs.
- Stop before mutation if the baseline cannot be captured completely.
- Stop and report if cleanup fails; do not continue to later scenarios on dirty state.

## Test harness requirements

Add a credential-gated live integration target or test group that is excluded/skipped by default. It should require explicit environment flags in addition to credentials, for example separate read-only and mutation enablement. Exact names may follow project conventions.

The harness must provide:

- typed configuration validation with no secret output;
- approved Kavita server/series/book IDs and tracker media IDs;
- baseline capture to an ignored temporary location;
- structured per-step logging with sensitive-value redaction;
- cleanup registered before the first mutation;
- independent restore routines for AniList, MAL, and Kavita;
- final readback/diff;
- a dry-run mode that performs all reads and prints only sanitized planned mutations;
- deterministic timeouts and no infinite polling.

Prefer API-level setup/assertions and simulator-level product actions. Do not add a production backdoor. Any Debug-only route used for UI state setup must be removed before final validation, consistent with prior project practice.

## Preconditions

Before touching live accounts:

1. The complete local suite passes.
2. The tracker-focused unit/integration suite passes repeatedly.
3. Release simulator analysis is clean.
4. The signed-in test accounts are verified identities, not inferred from token presence.
5. Sacrificial entries and restoration semantics have been approved.
6. The Kavita catalog snapshot is complete and live.
7. Dry-run output matches the intended media IDs and progress dimensions.
8. There are no unexpected pending tracker mutations from previous runs.

## Required live scenarios

Run the smallest mutation necessary for each scenario. It is acceptable to use deterministic mocked transport for fault injection, but the core connect/search/update/readback path must hit the real services.

### 1. OAuth and relaunch

For AniList and MAL independently:

- connect from the normal Settings button with bundled client configuration;
- verify the returned account identity;
- background the app and foreground it;
- terminate and relaunch;
- confirm connection health and identity persist;
- disconnect and reconnect once;
- confirm cancellation does not produce an error.

Do not record screenshots containing codes/tokens.

### 2. Search and identity matching

- Search the approved series.
- Confirm covers, alternate titles, year, format, and counts render where available.
- Verify the intended entry is either automatically matched with a documented score or appears in review.
- Exercise an ambiguous title fixture through the real UI using non-mutating search; confirm no automatic link.
- Confirm dismissing review does not mean ignore, while explicit ignore does.

### 3. Initial-link reconciliation

Exercise, across live service plus controlled baseline where practical:

- no existing remote entry;
- equal progress;
- tracker behind Kavita;
- tracker ahead of Kavita;
- completed/current conflict.

The tracker-ahead/conflict case must send no write before explicit review. Verify with remote readback, not only local queue state.

### 4. Chapter and volume payloads

- Use a volume-mapped series to make one approved change and verify only volume progress changes remotely.
- Use a chapter-mapped fixture/entry to verify only chapter progress changes.
- Verify a status transition to current and, if safely possible, completed.
- Verify explicit unread/reset changes only the mapped dimension.
- Restore the full original remote entries after each group.

If no approved live entry can safely test one dimension, document it as not executed rather than substituting an unrelated real title.

### 5. Offline queue and retry

- Take the simulator offline before a provider-side progress event.
- Confirm Kavita behavior follows the app's normal connectivity constraints and tracker work remains queued rather than reported successful.
- Relaunch while offline and confirm the queue persists.
- Restore networking and verify exactly one remote update is acknowledged.
- Confirm the user-facing pending state clears and no duplicate write follows a second foreground/relaunch.

Network Link Conditioner or an equivalent simulator/network control may be used. Do not disable the live Kavita host in a way that corrupts downloads or credentials.

### 6. Authentication expiry and refresh

- For AniList, use a controlled expired/revoked-token fixture for the UI/state transition unless an approved disposable token can be expired safely. Verify reconnect-required and queued-data retention.
- For MAL, verify real token refresh if the account/token timing permits; otherwise validate the refresh transaction against the service with an approved refresh token and document what was exercised.
- Confirm reconnect resumes queued work exactly once.

Never intentionally revoke the user's primary credentials.

### 7. Empty/incomplete cache protection

- Begin from a separate simulator/device state with mirrored tracker links but no populated Kavita book cache.
- Launch and verify there are no outbound tracker mutations.
- Populate only the series row and verify there is still no mutation.
- Complete a live Kavita book-list fetch and verify reconciliation occurs using the authoritative state.
- Repeat with airplane mode during restoration.

This scenario must use server-side request/readback evidence or instrumented transport evidence proving no tracker write occurred.

### 8. Background matching lifecycle

- Start the eligible Kavita Manga scan after connection.
- Browse Home/Library and enter/exit a reader while it runs.
- Terminate mid-scan and confirm resumable progress on relaunch.
- Verify non-manga libraries are excluded.
- Confirm high-confidence matches, ambiguous review items, failures, and explicit ignores have the expected persisted states.

Do not let a broad scan create remote entries. Auto-linked items may remain in reconciliation-pending until specifically approved.

### 9. Link management and service independence

- Link the approved series to both services.
- Unlink AniList only and confirm MAL remains linked.
- Verify unlink sends no zero/delete/reset mutation to AniList.
- Re-link and confirm initial reconciliation runs again.
- Simulate one service unavailable and verify the other continues independently.

### 10. iPhone and iPad UX

On the configured iPhone, exercise the complete happy path and recovery states. On the 13-inch iPad, verify Settings, review, link management, and navigation layouts. Confirm:

- fixed native bottom tab bar remains at the bottom;
- Library segmented control remains centered in its navigation bar;
- large accessibility text does not hide recovery actions;
- VoiceOver states are meaningful;
- reader chrome/content behavior is unaffected.

## Fault-injection scenarios

Use deterministic transport fixtures for conditions that should not be forced on live services:

- AniList HTTP 200 with GraphQL `errors`;
- malformed success payload;
- HTTP 401/403;
- HTTP 429 with and without retry timing;
- 5xx, timeout, connection loss, and cancellation;
- MAL refresh-token failure;
- stale retry racing a newer desired state.

For each, prove the mutation is retained or classified correctly and that Kavita progress remains available.

## Evidence to collect

Create a dated `Integration/` report that contains no secrets and records:

- branch and commit;
- marketing/build number;
- Xcode and simulator OS/device versions;
- tracker services and approved media IDs in a minimally identifying form;
- baseline and restored state hashes/sanitized field summaries;
- commands/tests run and pass/fail/skip totals;
- each live scenario and readback result;
- network/fault injection method;
- iPhone/iPad observations;
- Release analysis result;
- any unexecuted scenario and the exact reason;
- confirmation that Kavita and both tracker entries were restored.

Screenshots/video may be retained only if they contain no private account information or credentials. Do not commit personal account names unless Ram asks.

## Failure and cleanup procedure

On the first unexpected live result:

1. Stop further mutations.
2. Preserve sanitized diagnostics.
3. Run restoration for every service already touched.
4. Read back and compare restoration.
5. If restoration succeeds, report the failed scenario and do not mask it with a retry unless the cause is understood.
6. If restoration fails, keep the task open, report the exact remaining difference immediately, and do not upload a build.

Do not use broad delete/reset commands as cleanup.

## Definition of done

- Both services complete a real connect, identity, search, update, acknowledgement, relaunch, and disconnect/reconnect path, or any credential/provider limitation is explicitly documented.
- Initial reconciliation, optional chapter/volume fields, offline retry, incomplete-cache protection, matching review, and unlink behavior are proven.
- The complete suite and Release analysis pass after removal of any temporary hooks.
- Live tracker and Kavita states are read back and restored exactly.
- The `Integration/` report is complete and redacted.
- Root `AGENTS.md` is updated with the verified result and remaining limitations.

## Release boundary

Do not upload to TestFlight merely because validation passed. If the active user request includes shipping, follow the repository signing/export/upload checks, assign the next build number consistently in `project.yml` and the generated Xcode project, and state whether App Store Connect accepted the upload. Never release an App Store version without Ram's explicit instruction.
