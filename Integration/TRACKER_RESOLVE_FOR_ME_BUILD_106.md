# Resolve tracker tasks for me — build 106

## Behavior

Needs attention offers one Resolve all for me action; a series detail offers
Resolve for me. A compact sheet explains the defaults and offers one remembered
choice: skip future unrecognized files for the links handled in this run. Scan
again is under More. Work spans navigation, is single flight, reports progress,
and ends with a summary plus one account action per service needing sign-in.
A physical file excluded on both trackers is counted once in the summary.

- The first plausible ranked candidate without explicit metadata contradictions
  is selected. Fresh exact-ID AniList/MAL metadata is fetched and checked before
  committing the match. Weak/unrelated candidates are ignored reversibly.
- Decimal, special, range, ambiguous, and out-of-total automatic file values are
  excluded explicitly. Saved per-file manual values are preserved. Known numeric
  formulas preserve their offsets while excluding extras; ambiguous item-count
  rules pause instead of counting an extra as a regular chapter or volume.
- No safely publishable mapping pauses that link while preserving its rule.
  Tracker-ahead and conflicting statuses also pause. Remote entries and content-
  server checkpoints are not reset, deleted, or overwritten to clear a problem.
- Conservative completion requires known totals and complete numbered coverage.
  Gaps and unknown totals never become proof of Completed. Every later update
  from a resolved link also reads remote progress before sending and pauses if
  that would regress existing progress or conflict with its status.
- Temporary outages/rate limits save the selected identity, intent and retry
  deadline as pending reconciliation. They appear as Waiting to sync and resume
  on a later eligible live refresh, foreground check, or pending-work retry.
  Service cooldowns survive a restart and apply to fresh resolution batches.
  Reconnect cases preserve the candidate choices and require account sign-in.
- Permanent invalid entries/updates pause the affected link and remove obsolete
  queued work. Unassigned invalid updates can be discarded without remote writes.
- Bulk work respects active-server, tracker-filter and series scope. Paused and
  ignored decisions remain accessible for reconsideration. A paused link retains
  its original mapping; saving an explicit mapping can re-enable it. Preferences,
  pending resolution and pause state mirror with links, including the version-4
  synchronizable Keychain snapshot; older snapshots keep decoding safely.

A complete live content-server snapshot must match both the requested server
and series identity. Cached or unrelated snapshots cannot authorize publication.
The existing typed acknowledgement and per-link coalescing gates remain intact.

## Validation

- Continued clean codex/tracker-needs-attention; freshly fetched Forgejo main
  remains c8d11a8. Original checkout changes were preserved.
- Final production-source iPhone suite: 385 passed, zero failed, two expected
  credential-gated skips. Twenty-one added tests cover ranking, exact-ID metadata,
  exclusions, formulas/manual values, independent completion, counts, conflicts,
  later remote advances, safe deferral/resume, restart cooldown, scope, single
  flight, cancellation, unrelated snapshots and synchronized pause restoration.
- Populated in-memory iPhone and iPad UI suites each passed four tests. Follow-up
  Accessibility XXXL checks passed on both after shortening the sheet copy and
  using an icon-only native Cancel action. The remembered-choice switch, Resolve
  and Cancel remain reachable; Cancel changes no tracking decisions. Standard
  checks cover busy/completion feedback, individual scope, rate limits, one
  reconnect action, and reopening paused mappings. Screenshots were inspected.
- Temporary app-startup and AppState fixture hooks were removed before final
  production testing and packaging. The fake clients/stores and UI harness remain
  ignored under Build. No simulator was erased or account disconnected.
- Generic Release simulator analysis completed without diagnostics. Final-source
  signed Debug apps launched at Add Server on both simulators.
- No live tracker mutation harness or provider checkpoint write was enabled.
  The workstream-06 live mutation/readback limitations remain unchanged.

## Tracker management UI follow-up ideas

These are proposals for a separate pass, beyond build 106's compact resolve flow:

1. Make each account card itself the Account destination, with a single chevron.
   Remove its separate Account row. Keep one main Needs attention entry and put
   tracker filtering inside that destination, removing the repeated per-account
   Needs attention buttons from the overview.
2. Collapse Waiting and Ignored/Skipped by default, retaining their counts.
   After resolution the current screen still expands every skipped series; a
   compact completed state plus expandable sections would better support leaving.
3. Show one task description per series with small tracker status indicators.
   Both trackers currently repeat the same matching explanation in series rows.
   Reveal their separate controls only after opening the series.
4. Give a tracker link one main Manage destination. Put Change match, formula/
   custom mapping, unlinking, diagnostics and rescanning under clearly named
   secondary menus or Advanced. Account recovery should appear once per account.
5. On fixed-service mapping screens, show the tracker name once in the header.
   The current Tracker entry section plus an uneditable Service row repeats it.
   Keep an automatic-mapping summary and expose file exceptions when relevant.

## Distribution

The signed archive and separate local App Store export passed ZIP integrity,
Apple Distribution app/widget signatures, production push/CloudKit/TestFlight
and App Group entitlements, disabled debug entitlement, matching app/widget
versions and dSYM UUIDs, raster icons, encryption declaration and private-file
checks. Export options omit testFlightInternalTestingOnly.

App Store Connect reported "Upload succeeded" at 17:49:17 EDT on 2026-10-14
and began processing version 1.1/build 106. Upload acceptance is confirmed;
completed processing and availability to testers were not independently verified.
The branch is pushed to Forgejo. No public App Store release was performed.
