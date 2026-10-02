# Independent tracker chapter and volume mapping

Date: 2026-10-02
Branch: `claude/1.1-features`
Marketing version/build: 1.1 (90, unchanged)
Distribution: local implementation and source push only; no archive or upload

## Scope

This implements `anilist updates/04-chapter-volume-progress-mapping.md` on top
of tracker workstreams 01–03. Tracker chapter progress and volume progress are
now independently optional from calculation through queued persistence, service
encoding, acknowledgement validation, reconciliation, and review UI. Unknown is
never converted to zero, and no default rule copies one progress dimension into
the other.

## Rules and calculation

- The version-two rule schema explicitly distinguishes chapter-by-number,
  chapter-by-completed-count, volume-by-number, volume-by-completed-count,
  per-item custom mapping, and disabled progress.
- Number and count rules advance only through the completed prefix. Starting a
  partially read volume therefore leaves that volume incomplete rather than
  rounding it up.
- Number rules do not advance across gaps, duplicates, decimals, specials, or
  out-of-order incomplete items. Such catalogs remain Current and surface an
  explanation instead of being marked complete.
- Custom mappings may set a chapter value, a volume value, or both for each
  item. A completed-prefix item without a required mapping blocks publication;
  another missing mapping prevents automatic completion but does not discard
  otherwise confident progress. Stale mappings for removed items are ignored.
- Completion requires a complete authoritative provider snapshot, every item
  complete, complete accounting under the selected rule, and no tracker-total
  disagreement. Total mismatches retain the confidently known progress, remain
  Current, and stay visible for review.
- An authoritative unread state publishes an explicit zero only in the selected
  dimension. Disabled mappings retain the identity link and queue no mutation.

`TrackerDesiredState` carries optional chapter and volume values plus a typed
shared status. The status maps to each service only inside its client. Stable
version-two fingerprints include both optional dimensions, status, and a
canonical sorted-key encoding of the rule; concurrent callers also wait for the
shared per-link flush so a coalesced update cannot return while work is still in
flight.

## Compatibility and safety

- The decoder accepts all three synthesized rule representations written by the
  earlier build-90 implementation: book number, completed-book count, and
  manual-per-book.
- A legacy rule migrates only after a complete live snapshot proves that every
  item has the same persisted chapter or volume intent. Legacy manual values are
  retained in that recovered dimension.
- Empty or mixed catalogs cannot establish legacy intent. Their links enter
  `needsRuleReview`, appear in the quiet matching/settings review queue, delete
  any unsafe queued mutation, and retain their tracker identity.
- Reconfiguring or disabling a link immediately removes any mutation calculated
  under its previous rule. Disabled links become active without waiting for a
  live catalog because they cannot publish progress.
- Existing un-fingerprinted queue records continue to wait for live
  reconstruction. Workstream 01's tracker-ahead and status-conflict gates,
  retry classification, typed acknowledgement checks, and last-write ordering
  remain in force.

## Service payloads

- AniList sends `progress` only for known chapter progress and
  `progressVolumes` only for known volume progress.
- MyAnimeList sends `num_chapters_read` and `num_volumes_read` under the same
  independent rules.
- Both clients always map the typed status to the provider vocabulary, then
  validate every requested progress dimension and the returned status. An
  omitted dimension is left unchanged rather than validated as an invented
  zero.

## Configuration and review UI

Tracker mapping uses the plain-language choices **Each item is a volume**,
**Each item is a chapter**, **Custom mapping**, and **Do not sync progress**.
Number-based choices can either trust item numbers or count completed items and
apply an offset. Custom rows expose independent chapter and volume controls.
The live preview names known values and explicitly labels the other dimension
as unchanged. Mapping ambiguity and total mismatches are available from Tracker
Settings without interrupting reading or losing the link.

## Automated validation

- All 71 focused tracker rule, request payload, sync safety, matching policy,
  library scanner, and OAuth tests passed. Coverage includes volume-only and
  chapter-only AniList/MAL bodies, deliberate two-dimensional custom mappings,
  absent JSON/form fields, independent acknowledgements, partial and completed
  items, gaps, decimals, specials, total mismatches, authoritative zero resets,
  ambiguous legacy catalogs, every old encoding, schema round trips, and
  dimension/status/rule fingerprints.
- A 20-run concurrency stress pass completed 20 of 20. It exposed and then
  verified the fix for nondeterministic dictionary key order in otherwise
  equivalent rule fingerprints.
- The final complete iPad simulator suite passed 304 tests, failed zero, and
  skipped one credential-gated live Kavita test. An earlier complete run had the
  documented offscreen WebKit restoration failure; that test passed alone and
  the next complete run passed before the final 304-test run also passed.
- A clean generic Release simulator analysis using fresh external Derived Data
  completed without diagnostics.

## Simulator validation

Configured iOS 26.5 simulators:

- iPhone 17 Pro: `01462DD3-FC6E-442E-A27D-4FDC23075B13`
- 13-inch iPad: `56AFE8F8-7D33-4A2C-B600-EEF0CA2E75C7`

On iPhone, the final-source Debug build installed over the existing app without
resetting its Keychain. Home remained populated and both verified tracker
sessions and the existing matching state were retained. Existing live Kavita
links showed a chapter mapping preview with volume unchanged and a volume
mapping preview with chapter unchanged. The sheets were dismissed without
searching, saving, scanning, marking progress, opening a reader, or sending a
tracker mutation.

On iPad, a temporary in-memory volume fixture exercised all four choices at
Accessibility XXXL. The volume preview showed chapter unchanged, six completed
volumes, and Current. The fixture route was removed, its absence was verified,
the content size was restored to Large, and the final production source was
rebuilt, reinstalled, and launched at the normal Add Server screen.

No live Kavita checkpoint changed. Real AniList/MyAnimeList workstream-04
payload readback was intentionally not performed; that validation remains part
of workstream 06.

## Distribution status

Build 90 remains unchanged. The final app builds were local simulator Debug
builds signed to run locally. Nothing was archived, exported, uploaded to
TestFlight, submitted to App Store Connect, or released.
