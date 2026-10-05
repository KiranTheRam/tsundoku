# Automatic tracker progress mapping — build 102

## Behavior

Mixed chapter/volume catalogs previously defaulted to an empty custom rule,
requiring a manual value for every file. New manual and automatic series links
now default to automatic file-number mapping. Standard volume/chapter filenames
(`v03`, `Vol. 3`, `c027`, `Chapter 27`) take precedence, with structured Kavita
number/type metadata as the fallback. A filename naming both a volume and a
chapter controls chapters only; it does not declare the containing volume read.
Kavita filename basenames and special flags survive cache, sequence, and live
snapshot construction. Older cached payloads still decode.

Automatic rules independently publish the highest completed chapter and volume
numbers. Split/duplicate files sharing a number require every part to be read.
Partial files never advance a count, and uncontrolled dimensions remain omitted.
Known tracker totals bound automatic matches. Decimal specials, ranges,
ambiguous labels, provider specials, and beyond-total files are left unresolved
without blocking ordinary progress; automatic completion waits for a user choice.
Explicit exclusions do not affect progress or hold up completion. A manual
exception can supply one or both dimensions; invalid values block publishing.

The compact Mapping picker defaults to Automatic from file numbers. Files and
Exceptions lists detected values before any editing. Each file offers Automatic,
Choose tracker value, or Do not link this file. Numeric fields accept direct
entry and have a keyboard Done control on iPhone and iPad. The automatic rule
stores only exceptions, so newly added files are detected without editing the
saved rule. Existing nonempty custom mappings stay intact; Fill remaining files
automatically preserves their values and detects remaining/new files. Empty
custom review placeholders open as Automatic, but are changed only on Save.
Schema-three automatic rules persist exclusions as empty per-item values; older
rules retain their schema-two encoding and fingerprint. Legacy dimension recovery
and all complete-live-snapshot, remote-conflict, acknowledgement, coalescing,
and retry gates remain intact.

## Validation

- Final production-source configured iPhone suite: 346 passed, zero failures,
  two credential-gated skips. Added 21 mapping, cache/snapshot, and sync-engine
  tests. Initial focused run passed 43 tests before the additional cases.
- Generic Release simulator analysis completed without diagnostics.
- Temporary in-memory fixture checks driven by XCUITest passed on both preserved iOS 26.5
  simulators. They exercised detected mixed values, exclusion, direct chapter
  entry, and return to Automatic. Saved screenshots show unchanged standard
  mappings alongside the single exception. Initial driver failures were caused
  by querying picker options as static text and by keyboard/navigation handling;
  the final editor owns one keyboard toolbar at the Form level with explicit
  focus state. Both successful UI runs recorded a transient SwiftUI invalid-frame
  warning during keyboard/navigation transitions; screenshots showed intact
  layouts and the final unit suite recorded no runtime warnings.
- The fixture route was removed before the final suite, analysis, signing, and
  archive. Signed final-source Debug builds launched at populated iPhone Home
  and iPad Add Server, preserving setup and OAuth sessions.
- No reader was opened, no tracker mutation harness was enabled, and no provider
  checkpoint or tracker entry was deliberately changed. UI exception edits were
  held only in an in-memory fixture; no live link was saved.
- Signed archive and separate local App Store export passed ZIP integrity,
  Apple Distribution app/widget signatures, matching 1.1/102 versions,
  production push/CloudKit/TestFlight/App Group entitlements, disabled debug
  entitlement, matching dSYM UUIDs, raster icons, encryption declaration, and
  private-file checks. The earlier build 100 archive/export were preserved;
  App Store Connect rejected the initial 101 upload because its highest existing
  build was already 101. The identical implementation was rearchived as 102.

## Distribution

App Store Connect reported `Upload succeeded` at 14:50 EDT on 2026-10-05 and
began processing version 1.1 build 102. Processing does not confirm TestFlight
installation availability. The checked-in export options allow external testing.
No App Store release was submitted.
