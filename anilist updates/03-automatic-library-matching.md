# 03 — Automatic Kavita library matching

Status: implementation brief
Dependencies: workstream 01 is mandatory; workstream 02 supplies the intended connection trigger
Primary systems: Kavita catalog, tracker search, matching policy, persisted links, review queue

## Goal

After the user connects AniList or MyAnimeList, scan eligible Kavita manga in the background, automatically link only unambiguous high-confidence matches, and place uncertain cases in a quiet review queue. The user should be able to connect once and return to reading without matching every series manually.

Matching must never interrupt the reader, throw a stack of modal prompts, or publish progress before the safety and initial-reconciliation gates in workstream 01 succeed.

Read the repository-root `AGENTS.md` before implementing this brief.

## Current behavior

- Automatic matching is opportunistic and series-local. `SeriesDetailView.load` calls into tracker matching only after the series has read/completed book progress and a tracker is connected.
- The matching policy accepts an exact normalized title or a similarity score of at least 0.82 with at least a 0.15 lead over the next result.
- Ambiguous prompt decisions are persisted before the user actually chooses Configure or Later, so dismissing a prompt can suppress useful future guidance.
- Tracker search results expose too little metadata for confident manual review.
- A new link can currently trigger an immediate outbound sync. That must not happen without workstream 01's authoritative snapshot and remote-entry reconciliation.

## Product behavior

### Triggering

Start or resume a background scan when:

- a tracker account becomes validly connected;
- an eligible Kavita Manga library finishes a successful catalog refresh;
- a new series appears in an eligible library;
- the user taps `Scan library again` in tracker settings.

Do not restart a full scan on every launch. Persist scan version/state and incrementally process new, changed, failed, or previously ambiguous series.

### Eligibility

The initial implementation should scan only active Kavita libraries whose type is Manga. Do not match Kavita Books or Comics unless a later explicit product decision defines their tracker semantics. Preserve existing Komga/manual behavior; do not broaden it accidentally.

Skip:

- series already linked to the service;
- series with an explicit user rejection for the same normalized identity and catalog revision;
- series without enough title metadata to search safely;
- deleted/hidden provider records;
- items whose provider snapshot cannot be established as authoritative when reconciliation is needed.

### Outcomes

Every attempted match ends in one persisted state:

- `linked`: a unique high-confidence identity match whose progress reconciliation is also safe;
- `matchFoundNeedsProgressReview`: identity is confident but initial progress conflicts;
- `ambiguous`: plausible candidates need the user's choice;
- `noMatch`: no acceptable result, eligible for a later rescan when metadata or policy changes;
- `temporarilyFailed`: retryable network/rate-limit/service failure;
- `ignored`: explicit user decision, reversible from Settings.

Identity confidence and progress reconciliation are separate decisions. Never downgrade that distinction into one Boolean.

## Matching design

Build a normalized series identity from all trustworthy local metadata available:

- primary title;
- alternate/localized titles;
- publication year/date when present;
- format/type;
- author/artist names when reliable;
- volume count when the provider catalog is complete.

Return rich tracker candidates containing at least media ID, primary/native/alternate titles, cover, year, format, status, chapter count, volume count, and site URL when the service exposes them.

Use a transparent scoring model. Preserve the current conservative title thresholds as a baseline, then add corroborating signals without letting volume count or year overpower a title mismatch. Exact normalized alternate titles may count as exact. Penalize incompatible formats and implausible dates. Missing metadata should be neutral rather than a mismatch.

Automatic linking requires:

- a score above a documented high-confidence threshold;
- a documented margin over the runner-up;
- no strong contradictory signal;
- deterministic results independent of search ordering.

All other plausible results go to review. Store the score explanation so UI/tests can explain why a match was or was not automatic. Do not let an LLM or nondeterministic network inference decide links.

## Background scan architecture

Create a dedicated actor/service, separate from `SeriesDetailView`, responsible for scan orchestration.

- Enumerate eligible cached series without loading the entire decoded library into memory when a narrow fetch is possible.
- Use bounded concurrency. Start conservatively, for example two or three searches at once.
- Respect provider rate-limit headers and centralized backoff.
- Deduplicate identical normalized search queries within a run.
- Persist checkpoints after each series so termination/relaunch resumes safely.
- Cancel cleanly when the active server changes or the tracker disconnects.
- Keep failures per service independent: an AniList outage must not stop MAL matching or Kavita use.
- Avoid holding the main actor during catalog enumeration, scoring, or persistence.

The scan should be low priority and must not compete visibly with cover loading, reader page transfers, or Kavita progress writes. Pause or reduce activity during active reading if measurement shows contention.

## Persistence

Add a backward-compatible local record for match-review state, or extend an existing appropriate model. Persist:

- server ID, series ID, tracker service;
- series identity/revision used for the attempt;
- outcome and timestamp;
- candidate summaries and scoring explanations needed for review;
- retry count/next retry for temporary failures;
- explicit user decision and its timestamp;
- matching-policy version.

Do not store OAuth tokens in these records. Keep final tracker links in the existing link model and existing cross-device mirror. Decide deliberately whether ambiguous review items are device-local or mirrored; document the choice and prevent duplicate prompts either way.

A dismissed review screen is not the same as `ignored`. Only an explicit `Not this series`/`Ignore` action should suppress it.

## User interface

In tracker settings, add a compact library-sync section with:

- scanning/idle status;
- counts for linked, needs review, no match, and failed;
- `Review matches` when action is needed;
- `Scan library again`;
- explanatory copy that only Kavita Manga libraries are included.

The review list should show local and remote covers/titles together plus year, format, authors, and counts where available. Allow:

- accepting one candidate;
- searching manually;
- marking no suitable match;
- opening the tracker site for verification;
- resolving a separate initial-progress conflict.

Do not automatically present this screen over Home, a series page, or the reader. A passive badge/count is sufficient.

## Files to inspect

- `Tsundoku/Services/TrackerSyncEngine.swift`
- `Tsundoku/Trackers/TrackerClients.swift`
- `Tsundoku/UI/TrackerLinkView.swift`
- `Tsundoku/UI/TrackerSettingsView.swift`
- `Tsundoku/UI/SeriesDetailView.swift`
- `Tsundoku/Persistence/PersistentModels.swift`
- Kavita library/series cache query services
- `TsundokuTests/TrackerProgressRuleTests.swift`

## Required tests

Add deterministic coverage for:

- exact primary and alternate-title automatic matches;
- punctuation, case, diacritics, and localized-title normalization;
- similar titles with insufficient margin becoming ambiguous;
- contradictory year/format preventing automatic linking;
- stable results when candidate order changes;
- one series linked independently to AniList and MAL;
- only Kavita Manga libraries scanned;
- already-linked, ignored, unchanged no-match, and ineligible series skipped;
- new/changed series processed incrementally;
- bounded concurrency, query deduplication, rate-limit pause, retry, cancellation, and relaunch resume;
- dismissal does not persist ignore; explicit ignore does;
- confident identity with remote progress conflict enters progress review and sends no mutation;
- automatic link with safe/equal progress sends no redundant mutation;
- scanner never runs network work on the main actor;
- old stores open successfully after the persistence change.

Use fixture search responses. Unit and integration suites must not contact live trackers.

## Simulator validation

With the configured live Kavita instance and stubbed tracker transport:

- connect a fixture account and observe background scan status without a modal;
- verify eligible manga are processed and non-manga libraries are untouched;
- open Home, Library, series details, and the reader while the scan runs;
- confirm ambiguous items accumulate in Settings and can be reviewed later;
- terminate mid-scan, relaunch, and verify continuation without duplicate links;
- switch active servers and verify stale work is cancelled;
- confirm no live Kavita progress changes during the scan.

The real-service version of this pass belongs to workstream 06.

## Definition of done

- Connecting a service results in a resumable background scan with no required per-series setup.
- Only high-confidence, nonconflicting matches are activated automatically.
- Ambiguity and progress conflicts are reviewable without interrupting reading.
- Rate limits and relaunches do not lose or duplicate work.
- Focused tests, the complete suite, and Release analysis pass.
- Live Kavita/stubbed-tracker simulator validation passes on the configured iPhone; review layouts are checked on iPad.
- Add an `Integration/` note and update `AGENTS.md` when complete.

## Scope boundaries

Do not weaken confidence thresholds merely to increase match count. Do not use tracker search results as authority for Kavita catalog metadata. Do not mutate a real tracker account under this brief; live validation is explicitly isolated in workstream 06.
