# Tracker workstreams 01–03 live validation

Date: 2026-10-01
Branch: `claude/1.1-features`
Marketing version/build: 1.1 (90, unchanged)
Distribution: local validation only; no archive or upload

## Reusable local test setup

The configured `Tsundoku iPhone 17 Pro` simulator
`01462DD3-FC6E-442E-A27D-4FDC23075B13` now has verified AniList and
MyAnimeList test-account sessions for bundle identifier
`com.kramji12.KomgaReader`. OAuth access and refresh material remains in the
simulator Keychain. The two public client IDs remain only in the ignored
`Config/Personal.xcconfig`; their values are not recorded here or in Git.

Future local sessions can reuse this setup by selecting that simulator, keeping
the same bundle identifier, and opening Settings > AniList & MyAnimeList. Do not
erase or reset the simulator, delete its Keychain, change the bundle identifier,
or disconnect either tracker unless a test explicitly requires reauthorization.
Normal builds, installs with the same bundle identifier, app termination, and
relaunch preserve the setup. If a provider reports Reconnect Required, Ram must
complete the provider login interactively; passwords, tokens, cookies, and
client secrets must never be copied into the repository or chat.

A separate untracked local file whose name suggests account material is excluded
through `.git/info/exclude`. It was not opened, modified, or committed and is not
needed by Tsundoku's OAuth flow.

## Live OAuth and persistence

- AniList completed the native implicit authorization flow and verified the
  authenticated account before saving credentials.
- MyAnimeList completed authorization-code PKCE, exchanged the code without a
  client secret, and verified the authenticated account before saving credentials.
- Both provider detail screens showed Connected with the expected test identity.
- A cold app-process termination and relaunch retained both verified identities,
  tracker links, match results, and review decisions. Settings reported zero sync
  problems after relaunch.
- A transient AniList rate-limit state appeared as Temporarily unavailable while
  the last verified identity remained visible in its detail screen. Returning to
  the tracker list after recovery restored Connected without reauthorization.

## Live matching and reconciliation

- Connecting the accounts automatically started the Kavita Manga-library scan.
  The first run exercised provider rate limiting: three records were temporarily
  failed and the scanner displayed a shared pause. **Scan library again** resumed
  the saved work after the pause and finished Idle with zero failures.
- The completed scan retained 11 linked series, 17 review items, 9 no-match
  results, and 0 failed results at the end of validation. Automatic links and
  review candidates existed independently for AniList and MyAnimeList.
- The review list rendered real covers, localized/alternate titles, provider,
  outcome, candidate confidence, positive evidence, format, publication year,
  creators, and site actions. A 100% MyAnimeList title match with an insufficient
  runner-up margin correctly required an explicit choice; accepting it linked the
  series through the normal reconciliation engine.
- A confident AniList identity whose tracker entry was 34 chapters ahead of
  Kavita stopped at progress review and wrote nothing. **Keep unlinked** removed
  it from the actionable queue without changing the remote entry.
- A second AniList identity had equal numeric progress but a Planning-versus-
  Current status conflict. It also wrote nothing automatically. Explicitly
  choosing **Use Kavita progress** performed the live mutation, required the
  provider acknowledgement, activated the link, and reduced the review count.
- No Kavita reading checkpoint was changed during tracker validation.

## Automated and build validation

- The first complete iPad simulator run reproduced the previously documented
  offscreen WebKit restoration timing flake. That test passed alone immediately.
- The final complete run passed 289 tests, failed zero, and skipped one
  credential-gated live Kavita test.
- A clean Release simulator build with the real local public client IDs passed
  the tracker OAuth configuration preflight with zero errors or warnings. No
  configured value was printed by the preflight.
- The initial Release attempt exhausted the host volume while writing disposable
  Xcode artifacts. Those artifacts were moved intact to the external workspace
  drive, and the successful build used external Derived Data. Simulator data and
  Keychain state were not moved or reset.

The host data volume had less than 1 GiB available at the end of validation.
Future XcodeBuildMCP sessions should set `derivedDataPath` to the reusable
external `/Volumes/Samsung 2TB/AI/XcodeDerivedData/Tsundoku` directory before
running builds or tests. The clean Release log is preserved alongside it as
`/Volumes/Samsung 2TB/AI/XcodeDerivedData/Tsundoku-release-build-2026-10-01.log`.
This build-cache location is machine-local and contains no OAuth credentials.

## Distribution status

Build 90 remains unchanged. Nothing was archived, exported, uploaded to
TestFlight, submitted to App Store Connect, or released.
