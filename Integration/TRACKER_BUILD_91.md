# Tracker TestFlight build 91

Date: 2026-10-03
Branch: `claude/1.1-features`
Marketing version/build: 1.1 (91)
Distribution: App Store Connect / TestFlight upload accepted and processing

## Included source

Build 91 contains PR 3 through tracker status and recovery workstream 05 plus
the committed, test-target-only workstream-06 validation harness. The harness
remains disabled by default and no live tracker read or mutation was enabled for
this release. Its approval gates, simulator-local baseline, redacted logging,
independent cleanup, omitted-dimension verification, and field-level restoration
checks are documented in `TRACKER_WORKSTREAM_06_LIVE_VALIDATION.md`.

The previously local work was committed as:

- `a70cf96` — guarded live tracker validation;
- `ae673b7` — version 1.1 build 91 numbering.

The working tree was clean before export. Both `project.yml` and the checked-in
Xcode project carry build 91 for the app and widget.

## Review and validation

- `git diff --check` passed.
- Complete configured-iPad suite: 317 passed, 0 failed, 2 expected
  credential-gated skips.
- Fresh generic Release simulator analysis completed with exit status zero and
  no diagnostics.
- Signed Debug builds installed and launched on the preserved iPhone and iPad.
  The iPhone rendered populated Home rails and the iPad rendered Add Server.
  Runtime logs contained no app or tracker error; the simulator's known duplicate
  WebKit accessibility-class warning remained external to the app.
- No reader was opened and no provider checkpoint, OAuth session, tracker link,
  queued mutation, matching decision, or remote tracker entry changed.

## Archive and package verification

`Build/Tsundoku-91.xcarchive` and the separate local App Store export were
verified before handoff:

- app and widget are version 1.1 build 91;
- deployment target is iOS/iPadOS 26.0;
- archive app/widget code signatures validate;
- app and widget executable UUIDs match their dSYMs;
- exported app and widget are signed by Apple Distribution for team
  `Y6MB8N45Y8`;
- exported entitlements contain production push, CloudKit, the shared App Group,
  and TestFlight beta reporting while `get-task-allow` is false;
- app icons are valid raster PNG files;
- `ITSAppUsesNonExemptEncryption` is false;
- the IPA passes ZIP integrity and contains neither `Personal.xcconfig` nor
  `kavita_creds.txt`;
- `Build/ExportOptions.plist` does not restrict the package to internal testing.

## Upload status

The first export attempt stopped before package creation because Xcode's saved
Apple account had lost App Store Connect authorization. After Ram refreshed the
account, the unchanged verified archive exported successfully. App Store Connect
reported `Upload succeeded` at 10:02 EDT on 2026-10-03 and confirmed that the
uploaded package is processing.

Processing is not the same as TestFlight installation availability. Build 91
was not submitted for App Review or released to the App Store.
