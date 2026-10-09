# 04 — Independent chapter and volume progress mapping

Status: implementation brief
Dependency: use workstream 01's typed acknowledgements and authoritative snapshots
Primary systems: progress rules, tracker request payloads, link configuration, completion calculation

## Goal

Represent chapter progress and volume progress independently. A Kavita volume archive should update tracker volume progress without inventing chapter progress, while true chapter-based libraries may update chapters without fabricating volumes.

The app must only send values it can derive reliably. “Unknown” is not zero.

Read the repository-root `AGENTS.md` before implementing this brief.

## Current behavior

- `TrackerClient.update(mediaID:progress:volumeProgress:status:)` requires an integer chapter-style `progress` and permits an optional volume value.
- `TrackerProgressCalculator` always produces required `chapterProgress` plus optional `volumeProgress`.
- Volume-oriented rules can send the same book/volume count as both chapter and volume progress.
- Rules currently include behavior equivalent to book number, completed book count, and manual per-book mapping.
- AniList and MAL model chapters and volumes as separate fields. Sending a volume number as chapter progress creates misleading data.

## Required model

Introduce a structured desired tracker state along these lines, adapted to project naming:

```swift
struct TrackerDesiredState: Sendable, Equatable {
    var chapterProgress: Int?
    var volumeProgress: Int?
    var status: TrackerReadingStatus
}
```

At least one progress dimension must be known for an in-progress update, unless the mutation intentionally changes status only. Preserve `nil` all the way through client encoding so absent values are omitted from the request rather than serialized as zero.

Use typed statuses instead of passing raw strings through the engine. Service clients should map the shared status to AniList/MAL values.

## Progress rule behavior

Replace ambiguous rules with explicit semantics. A suitable backward-compatible rule set may include:

- `chaptersFromBookNumber`: for catalogs where each Kavita item corresponds to a chapter and numbering is trustworthy;
- `chaptersFromCompletedItemCount`: for sequential chapter archives without reliable numeric labels;
- `volumesFromBookNumber`: for one archive per volume with trustworthy numbering;
- `volumesFromCompletedItemCount`: for sequential volume archives;
- `manualPerItem`: explicit chapter and/or volume output for exceptional catalogs;
- `disabled`: retain the link but do not publish progress.

Names may differ, but chapter and volume intent must be explicit. Do not create a default rule that populates both fields from the same number.

Migrate existing rules conservatively:

- Determine whether the old rule was created for a volume-oriented or chapter-oriented series using persisted configuration, not a new heuristic at decode time.
- If intent cannot be recovered, mark the link `needsRuleReview` and do not send a mutation.
- Preserve manual mappings without losing values.
- Version the rule schema and add decode tests for every previously persisted representation.

## Mapping requirements

### Volume archives

When each Kavita book is one tankōbon/volume:

- report completed/current volume progress in `volumeProgress`;
- omit `chapterProgress` unless the app has a separate reliable chapter mapping;
- do not use page number as tracker chapter progress;
- do not round a partial volume up to completed volume progress;
- define whether starting a volume counts the previous completed volume or the current volume, and use that rule consistently in UI/tests.

Recommended default: volume progress is the count/number of fully completed volumes. Status may be current while the active volume is partial.

### Chapter archives

When each Kavita book is one chapter:

- report chapter progress only from completed chapters or a documented current-item rule;
- omit volume progress unless reliable metadata maps chapters to volumes;
- handle specials/decimal chapter numbers without silently truncating into a later chapter.

### Mixed or omnibus catalogs

Do not guess. Require a manual rule or disable automatic progress for the link. Show the reason and keep matching/link identity intact.

### Completion

Mark a tracker entry completed only when:

- the provider snapshot is authoritative and complete;
- all eligible story items are complete under the selected rule;
- the rule can account for specials/unknown items without false completion.

If total volumes/chapters from the tracker disagree with the provider, do not clamp silently. Send the confidently known progress and surface the mismatch for review. Never regress a completed remote entry automatically during first-link reconciliation.

### Unread/reset

Manual Mark Unread in Kavita may legitimately produce zero progress after a live authoritative snapshot. Encode zero only for the dimension controlled by the rule; leave unrelated dimensions absent. This explicit reset must flow through workstream 01's ordering and conflict protections.

## Service payloads

For AniList:

- include `progress` only when `chapterProgress` is non-nil;
- include `progressVolumes` only when `volumeProgress` is non-nil;
- include the service status mapped from the typed status;
- decode and validate both returned progress dimensions.

For MAL:

- include `num_chapters_read` only when chapter progress is known;
- include `num_volumes_read` only when volume progress is known;
- avoid form fields whose absence means “leave unchanged” if their value is unknown;
- decode and validate the returned fields.

Add request-body tests that assert absence as well as presence. A test that checks only the expected number is insufficient if the wrong extra field is still sent.

## User interface

Update tracker link configuration so the user selects what a Kavita item represents using plain language:

- `Each item is a volume`
- `Each item is a chapter`
- `Custom mapping`
- `Do not sync progress`

Show a live preview before saving, for example:

> Kavita: Volume 7 partially read → AniList: 6 volumes, chapter unchanged, Current

Avoid hardcoded “chapter progress” labels in generic tracker status and error copy. Display only dimensions known for that link.

Automatic matching may suggest a rule from Kavita library type and metadata, but must not activate a mixed/uncertain rule without review.

## Files to inspect

- `Tsundoku/Services/TrackerSyncEngine.swift`
- `Tsundoku/Trackers/TrackerClients.swift`
- tracker progress-rule definitions and calculator
- `Tsundoku/Persistence/PersistentModels.swift`
- `Tsundoku/UI/TrackerLinkView.swift`
- `Tsundoku/UI/TrackerSettingsView.swift`
- bulk Mark Read/Unread flows and series progress aggregation
- `TsundokuTests/TrackerProgressRuleTests.swift`
- `TsundokuTests/TrackerClientPayloadTests.swift`

## Required tests

Cover at least:

- volume rule produces volume-only payloads for AniList and MAL;
- chapter rule produces chapter-only payloads;
- manual rule can deliberately produce both;
- nil fields are absent from JSON/form bodies;
- partial first volume, completed first volume, gaps, specials, decimal chapters, and out-of-order labels;
- fully complete authoritative series versus partial/incomplete catalog;
- tracker/provider total mismatch;
- Mark Unread emits explicit zero only for the mapped dimension;
- mixed/ambiguous catalogs require review and send nothing;
- old rule encodings migrate safely or stop for review;
- desired-state fingerprint distinguishes chapter, volume, and status changes;
- returned acknowledgements validate both dimensions independently.

Use representative Kavita fixtures for single-volume, multi-volume, chapter, omnibus, and special-item series.

## Simulator validation

With stubbed tracker clients and live Kavita catalog data:

- configure one known volume-based manga and verify the preview/payload is volume-only;
- configure a chapter fixture and verify chapter-only behavior;
- inspect incomplete and completed states;
- exercise Mark Read and Mark Unread while confirming the correct desired state is queued;
- verify no reader pages are turned and restore any live Kavita state changed for the check;
- check configuration UI on iPhone and iPad, including accessibility text sizes.

Real AniList/MAL readback belongs to workstream 06.

## Definition of done

- The shared model and both service clients support independently optional chapter and volume values.
- No default mapping fabricates one dimension from the other.
- Existing saved rules migrate without unsafe writes.
- Completion and unread behavior require authoritative snapshots.
- Payload, calculator, migration, UI, and complete test suites pass.
- Release analysis is clean and simulator validation matches expected payload previews.
- Add an `Integration/` note and update `AGENTS.md` when complete.

## Scope boundaries

Do not scrape chapters from archive contents or infer volume/chapter equivalence from page counts. Do not silently rewrite remote tracker history during rule migration. This workstream changes mapping semantics, not series identity matching.
