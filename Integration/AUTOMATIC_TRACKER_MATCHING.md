# Automatic Kavita library matching

Date: 2026-10-01
Branch: `claude/1.1-features`
Marketing version/build: 1.1 (90, unchanged)
Distribution: local implementation only; no archive or upload

## Scope

This implements `anilist updates/03-automatic-library-matching.md` on the same
unreleased branch and working tree as tracker safety workstream 01 and OAuth
workstream 02. The initial implementation did not contact a real AniList or
MyAnimeList account; the later live validation is documented in
`Integration/TRACKER_WORKSTREAMS_01_03_LIVE_VALIDATION.md`.

## Background matching

- `TrackerLibraryScanner` is a dedicated actor. A valid tracker connection,
  successful cached Kavita catalog update, newly cached manga series, or the
  explicit **Scan library again** action starts or resumes work.
- Only active Kavita libraries reported as Manga are included. Komga retains its
  prior manual/series-local behavior; Kavita Books, Comics, hidden records,
  unsafe short titles, existing links, and unchanged explicit ignores are
  excluded.
- Per-service state is independent. A scan is invalidated when its tracker
  disconnects, its active server changes, or a newer scan supersedes it.
- Search runs at utility priority with at most two requests in flight, normalized
  queries are deduplicated within a run, and each completed series is saved
  before the next begins. A terminated scan therefore resumes without repeating
  completed series.
- Rate limits establish a shared pause for the remaining service work. Transient
  failures use bounded exponential backoff; authentication, validation, and
  permanent failures remain visible and require user action instead of looping.
- The scanner narrowly fetches cached rows for the active server and eligible
  library IDs, then decodes and scores them off the main actor.

## Identity policy and safety

- `TrackerSeriesIdentity` combines primary, localized/alternate titles,
  publication year, Manga format, creator names, complete catalog volume count,
  and a stable catalog revision.
- AniList and MAL searches now retain primary/native/alternate titles, cover,
  year, format, status, chapter and volume counts, site URL, and authors when the
  provider exposes them.
- Policy version 1 uses deterministic case/width/diacritic/punctuation folding,
  a documented 0.86 high-confidence threshold, a 0.15 runner-up margin, and a
  0.58 plausible threshold. Exact alternate titles count as exact. Fuzzy title
  evidence is capped until corroborated by metadata, while incompatible format
  and implausible publication year prevent an automatic link. Stable media-ID
  ordering removes search-order dependence.
- Candidate records retain positive signals and contradictions so Settings and
  tests can explain the score. No LLM or nondeterministic inference selects a
  link.
- Identity confidence and progress reconciliation remain separate. A confident
  match asks the workstream-01 engine for a complete live Kavita series snapshot,
  reads the remote tracker entry, and only then activates. Equal progress sends
  no redundant mutation; tracker-ahead or status-conflict progress enters review
  and writes nothing; missing or tracker-behind entries follow the existing
  validated acknowledgement path. An unavailable authoritative snapshot defers
  rather than publishing cached progress.

## Persistence and review UI

- Device-local `TrackerMatchRecord` stores server/series/service identity,
  catalog revision, outcome, timestamp, rich scored candidates, retry state,
  explicit decision, and matching-policy version. Final links continue through
  the existing cross-device link mirror. Derived ambiguous results intentionally
  remain local and can be rebuilt.
- Persisted outcomes are `linked`, `matchFoundNeedsProgressReview`, `ambiguous`,
  `noMatch`, `temporarilyFailed`, and reversible `ignored`.
- Tracker Settings shows a compact status/count section, passive review badge,
  and manual rescan. The nonmodal review list groups actionable, unsuccessful,
  and ignored items.
- Review details place Kavita and tracker identity metadata together, explain
  confidence, open the provider site, accept a candidate, open manual search, or
  explicitly reject the series. Merely leaving the screen records nothing.
- Progress conflicts have their own Kavita/tracker comparison and explicit
  **Use Kavita progress** or **Keep unlinked** actions.
- The old opportunistic Kavita series-detail prompt was removed. Komga/manual
  setup is unchanged, and Configure/Later prompt suppression is recorded only
  after the user chooses an action.

## Compatibility

- New `Series` metadata decodes with empty/nil defaults, so old cached payloads
  remain readable. The local SwiftData store performs lightweight migration when
  the new match entity is added.
- The scanner reconsiders an unchanged record only for a retry, explicit rescan,
  identity revision change, or matching-policy version change. Explicit ignores
  remain skipped until the user chooses **Reconsider this series**.
- Device reset and per-service link removal include the new derived records. No
  OAuth credential is stored in match state.

## Validation

Configured iOS 26.5 simulators:

- iPhone 17 Pro: `01462DD3-FC6E-442E-A27D-4FDC23075B13`
- 13-inch iPad: `56AFE8F8-7D33-4A2C-B600-EEF0CA2E75C7`

Automated validation:

- 19 focused matching/search tests passed, covering exact and localized titles,
  normalization, insufficient margins, contradictory metadata, deterministic
  ordering, independent AniList/MAL links, Manga-only eligibility, skip and
  incremental rules, query deduplication, bounded concurrency, off-main network
  work, rate-limit retry, cancellation/relaunch checkpoints, explicit ignore,
  progress-review separation, rich provider payloads, and old-store migration.
- Existing tracker safety coverage continued to prove that conflict links send no
  mutation and equal progress sends no redundant mutation.
- The complete suite passed 290 tests with zero failures and one credential-gated
  live Kavita test skipped. The documented offscreen WebKit restoration test
  failed once, passed alone, and passed in the final complete run without a code
  change.
- Generic Release simulator analysis completed without diagnostics using
  non-production fixture client IDs.

Simulator validation:

- The production-source Debug app built, signed, installed, and launched on the
  configured iPhone with populated Home rails and no app/tracker runtime error.
  Tracker Settings showed the compact idle counts without presenting a modal.
- A temporary Debug-only in-memory fixture route exercised populated counts,
  grouped review results, candidate explanations, manual search/ignore/site
  actions, and the separate progress-conflict actions on iPhone and iPad. The
  route was removed, its absence was verified, and the production source was
  rebuilt and relaunched afterward.
- Initial implementation validation did not authorize or mutate a real tracker.
  Follow-up validation used dedicated test accounts, exercised safe and explicit
  mutation paths, and did not change live Kavita progress. See
  `Integration/TRACKER_WORKSTREAMS_01_03_LIVE_VALIDATION.md`.

## Distribution status

Build 90 remains unchanged to match workstreams 01 and 02. Registered public
AniList and MyAnimeList client IDs are now available only in the ignored local
`Config/Personal.xcconfig`; they are not committed. The Release preflight passed
with those values during follow-up validation. No archive, export, TestFlight
upload, or App Store action was performed.
