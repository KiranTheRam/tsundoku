# Komga Reader agent handoff

This is the authoritative onboarding document for coding agents working in
`/Users/ram/AI/reader`. Read it before changing the project. The similarly named
`agents.me` exists only as a pointer to this file.

## Product and user expectations

Komga Reader is a personal, native Swift 6/SwiftUI manga and comics reader for
iPhone and iPad. It targets iOS/iPadOS 26+ and Komga 1.25+. Komga is the only
content source and the source of truth for reading progress. The intended
experience is comparable to Tachimanga's core reader, without third-party
source extensions.

The user is actively testing through TestFlight and normally expects a requested
fix to be implemented, verified, assigned a new build number, signed, and
uploaded. State clearly when a build is merely local versus uploaded. Do not
make the app publicly available; TestFlight distribution is intended only for
the user/internal tester.

Important UX preferences established through testing:

- Preserve reader settings across app updates and launches.
- Reader page content stays neutral; reader chrome must remain dark and legible
  regardless of the page artwork.
- Reader taps: only the far left/right edges turn pages in paged modes. A center
  tap toggles chrome. Top/bottom taps in vertical mode must never move position.
- In-reader Komga checkpoint writes are silent. Show a sync toast only for the
  final checkpoint after leaving the reader.
- Manual Mark Read/Mark Unread actions always show completion or error toasts.
- Library/catalog data should remain visible from cache during refreshes.
- Covers use a consistent manga-cover aspect ratio and crop to fill.
- iPad uses the same custom navigation bar design at the configurable top or
  bottom. Search is separate. Library scopes join the custom bar rather than
  appearing in a second navigation bar.
- On compact devices, expanding Library collapses the primary button labels to
  icons to make room for Series, Collections, and Readlists.

## Current snapshot

- Snapshot date: 2026-07-16.
- Marketing version: `1.0`.
- Current build number: `19` in both `project.yml` and the checked-in Xcode
  project.
- Build 19 was successfully archived and uploaded to App Store Connect and was
  processing when this handoff was written.
- App Store Connect Apple ID: `6791371915`.
- Bundle ID: `com.kramji12.KomgaReader`.
- Apple team: `Y6MB8N45Y8`.
- CloudKit container: `iCloud.com.kramji12.KomgaReader`.
- Latest unit result: 42 tests passed, 0 failed, on the iOS 26.5 iPhone 17 Pro
  simulator.
- This directory is currently **not a Git worktree**. Do not assume commits,
  branches, or rollback through Git are available.
- `project.yml` is the project source of truth; the generated
  `KomgaReader.xcodeproj` is also checked in for convenience.

## Security and live services

- The user's real Komga endpoint is `https://komga.kirantheram.com`.
- Credentials and API keys are deliberately not documented here or committed.
  The user supplied credentials in an earlier private conversation, and some
  existing simulator installations already have a device API key in Keychain.
  Ask the user if fresh authentication is necessary.
- Never print, commit, or add Komga passwords/API keys, tracker secrets, Apple
  tokens, or Keychain contents to onboarding files or logs.
- `Config/Personal.xcconfig` is gitignored and contains personal signing and
  tracker values. Do not expose its values. Use
  `Config/Personal.xcconfig.example` when documenting setup.
- Live Komga testing is authorized, but avoid bulk/destructive changes. If a
  test changes read state, restore it and report what was changed.
- AniList and MyAnimeList can be configured in the app, but live tracker syncing
  has intentionally been deferred by the user. Do not assume it is validated.

## Architecture map

Start with these files:

- `KomgaReader/App/KomgaReaderApp.swift`: app entry, dependency injection,
  scene-phase background progress flush, background URLSession callback.
- `KomgaReader/App/AppState.swift`: active server/profile, shared services,
  preferences, CloudKit account status, cache refresh helpers.
- `KomgaReader/UI/RootView.swift`: iPhone/iPad shells and custom navigation bar.
- `KomgaReader/Networking/KomgaClient.swift`: REST transport and Komga endpoints.
- `KomgaReader/Networking/KomgaDTOs.swift`: DTO-to-domain mapping, including
  Komga read-progress modification timestamps.
- `KomgaReader/Reader/ReaderScreen.swift`: reader SwiftUI state, live Komga
  resume fetch, reader preferences, exit checkpoint.
- `KomgaReader/Reader/ReaderCollectionController.swift`: UIKit collection reader,
  layout, paging/scrolling, taps, realtime visible-page reporting, preloading.
- `KomgaReader/Services/ProgressCoordinator.swift`: durable progress queue,
  conflict resolution, background flush, toasts, manual read/unread operations.
- `KomgaReader/Services/PageLoader.swift`: page transfers and decoded/data caches.
- `KomgaReader/Services/DownloadManager.swift`: background downloads and packages.
- `KomgaReader/Persistence/AppModelContainer.swift`: split SwiftData stores.
- `KomgaReader/Persistence/PersistentModels.swift`: CloudKit and local models.
- `KomgaReader/UI/SeriesDetailView.swift`: volume/chapter rows, downloads, visible
  action menus, manual Mark Read/Mark Unread.
- `KomgaReader/UI/Shared/ProgressSyncToast.swift`: progress/manual-status toast UI.
- `KomgaReader/Trackers/`: AniList/MAL OAuth and clients.

Shared services are `@MainActor @Observable` objects injected through the SwiftUI
environment. The reader deliberately uses a UIKit `UICollectionViewController`
inside SwiftUI for predictable paging, continuous scrolling, zoom, prefetch, and
memory behavior.

## Persistence and synchronization invariants

There are two SwiftData configurations:

- CloudKit-backed (`cloudKitDatabase: .automatic`): server profiles without
  secrets, preferences, bookmarks, history metadata, and tracker links.
- Device-local: catalog cache, pending Komga progress, downloads, and tracker
  mutations.

Do not reintroduce the removed local-only fallback for the CloudKit store. The
app now exposes iCloud availability in Settings instead of silently disabling
CloudKit. The archive must retain the iCloud container and remote-notification
entitlements.

Komga progress rules:

1. On reader open, fetch both the live book and page manifest. A live Komga
   checkpoint wins over CloudKit/local history. A newer unacknowledged local
   pending checkpoint may win until it is sent.
2. Internal page indices are zero-based; Komga progress is one-based.
3. The initial reader restore updates visible UI but is **not** a settled reading
   event and must not write progress or show a toast.
4. Settled in-reader page changes are saved locally and synced with a two-second
   debounce, silently.
5. Reader exit records an immediate checkpoint, starts a finite UIKit background
   task, and is the only automatic progress operation that requests a toast.
6. Pending mutations survive launch and retry with backoff. Cancellation caused
   by replacing a debounce is coordination, not a user-visible error.
7. Explicit progress regressions are supported. A backwards write uses Komga
   Mark Unread followed by a page write when the target is beyond page 1.
8. A newer server checkpoint beats an older local checkpoint; a newer local
   checkpoint can move forwards or backwards. Do not restore the old “furthest
   page wins” behavior.
9. Manual Mark Read/Mark Unread cancels stale pending progress for that book,
   awaits Komga, refreshes the row, and shows a dedicated success/error toast.

Reader layout invariants:

- RTL units are reversed, but page identity remains chronological.
- Do not report visibility until initial collection layout and positioning finish.
- In vertical mode, the current page is sampled near the top reading line, not
  viewport center, to avoid skipping short pages.
- Opening a vertical or RTL reader must not accidentally write the last page.
- Page preloading currently keeps two pages behind and six pages ahead.

## Current implemented feature set

- Multiple Komga profiles with synchronizable Keychain API keys.
- Trusted HTTPS, with narrowly restricted LAN-only HTTP support.
- Home with Continue Reading, recently updated, history, and downloads.
- Library selection including All Libraries and a per-server default library.
- Series, collections, readlists, search, cached catalog fallback, and manual
  cover refresh.
- Consistently cropped manga-cover cards.
- Paged LTR, paged RTL, and vertical continuous reader modes.
- Spreads, cover-alone handling, wide-page splitting, border crop, pinch and
  double-tap zoom, brightness, bookmarks, slider, keyboard controls, cross-book
  navigation, realtime page number, loading progress, and prefetch.
- Komga progress write-back, cross-device resume through Komga, offline durable
  queue, exit/background flush, and sync-problem UI.
- Manual volume/chapter Mark Read and Mark Unread with Komga acknowledgement.
- Background rendered-page downloads with storage controls.
- AniList implicit OAuth and MAL PKCE scaffolding, matching/link UI, and queued
  outbound tracker updates.

## Build, test, and simulator workflow

Host state at handoff:

- Xcode 26.6 (`17F113`).
- Useful iOS 26.5 simulator IDs:
  - iPhone 17 Pro: `4D297291-A112-4C59-9E2D-C79108A540D4`
  - iPad mini (A17 Pro): `0EFC1F35-18D3-4471-8B9D-9576A2DB26BC`
- There are duplicate iOS 27 simulators with the same device names. Prefer exact
  IDs/destinations; name-based automation has selected the wrong runtime before.
- Disk space is often critically low. Check `df -h /` before builds. It is safe
  to remove disposable `DerivedData`, `.archive-derived-data`, and exported IPA
  directories, but preserve user source/data and the latest archive as needed.

Regenerate after changing `project.yml` when XcodeGen is available:

```sh
xcodegen generate
```

Run unit tests on the known iOS 26.5 simulator:

```sh
xcodebuild test -quiet \
  -project KomgaReader.xcodeproj \
  -scheme KomgaReader \
  -destination 'platform=iOS Simulator,id=4D297291-A112-4C59-9E2D-C79108A540D4' \
  -only-testing:KomgaReaderTests \
  CODE_SIGNING_ALLOWED=NO
```

Because quiet XCTest output may omit the summary, inspect the newest result:

```sh
find "$HOME/Library/Developer/Xcode/DerivedData" -path '*.xcresult' -type d -print0 \
  | xargs -0 ls -td | head -1 \
  | xargs -I{} xcrun xcresulttool get test-results summary --path '{}' --compact
```

Use XcodeBuildMCP for simulator UI work when available. Always inspect its
session defaults first. With duplicate simulator names, confirm the exact device
that actually booted using `xcrun simctl list devices | rg '\(Booted\)'`.

## Signing and TestFlight

For a TestFlight release:

1. Increment `CURRENT_PROJECT_VERSION` in `project.yml`. If you do not regenerate
   the project, also update both build configurations in
   `KomgaReader.xcodeproj/project.pbxproj`.
2. Run the tests and proportionate simulator/live checks.
3. Archive with automatic signing:

```sh
rm -rf .archive-derived-data "Build/KomgaReader-<BUILD>.xcarchive"
xcodebuild archive -quiet \
  -project KomgaReader.xcodeproj \
  -scheme KomgaReader \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "Build/KomgaReader-<BUILD>.xcarchive" \
  -derivedDataPath .archive-derived-data \
  DEVELOPMENT_TEAM=Y6MB8N45Y8 \
  CODE_SIGN_STYLE=Automatic \
  -allowProvisioningUpdates
```

4. Verify the archive build number and entitlements. App icons must be valid
   raster assets; an earlier SVG icon caused `ITMS-90013 Corrupt Image File`.
5. Upload using the checked-in `Build/ExportOptions.plist`:

```sh
rm -rf "Build/KomgaReader-<BUILD>-export"
xcodebuild -exportArchive \
  -archivePath "Build/KomgaReader-<BUILD>.xcarchive" \
  -exportPath "Build/KomgaReader-<BUILD>-export" \
  -exportOptionsPlist Build/ExportOptions.plist \
  -allowProvisioningUpdates
```

Wait for `Upload succeeded` and report that Apple is processing the build. The
Xcode account/signing session currently works. The Chrome App Store Connect
session was expired when last checked; command-line upload does not depend on it.

## Known validation gaps and caution areas

- Live AniList/MAL end-to-end syncing and token expiry behavior remain deferred.
- CloudKit entitlements and local configuration are verified, but the production
  schema was not recently audited in CloudKit Console because the web session
  expired. Komga progress does not depend on CloudKit.
- Physical-device background transfer relaunch, force-quit behavior, and long
  offline sessions still need more testing.
- Continue profiling 500-page books for memory growth and stale image requests.
- Manual force-quit can terminate iOS background execution; pending progress
  must remain durable and retry next launch.
- Background downloads should use the existing background URLSession path. Do
  not replace it with foreground tasks.
- Avoid broad navigation rewrites: the custom bar behavior reflects many rounds
  of user feedback and has regression tests.

## Before handing off another change

- Keep changes scoped and preserve cached/offline behavior.
- Add or update tests for pure policies, page math, and state transitions.
- Verify both iPhone and iPad layouts when navigation or reader chrome changes.
- Verify Komga write-back rather than assuming a local row update means success.
- Do not claim a TestFlight build is available until upload succeeds; distinguish
  “processing” from “ready to install.”
- Update this file when architecture, build numbers, validation status, or major
  UX invariants change.
