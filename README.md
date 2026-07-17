# Komga Reader

A native Swift 6/SwiftUI reader for iPhone and iPad, targeting iOS/iPadOS 26 and Komga 1.25 or newer.

## Current implementation

- Adaptive iPhone tab shell and iPad split-view shell.
- Multiple Komga profiles with server-scoped identifiers and synchronizable Keychain API keys.
- HTTPS enforcement with a narrow exception for private, link-local, loopback, `.local`, and unqualified LAN HTTP hosts.
- Komga library, collection, readlist, series, book, search, poster, page-manifest, and page-streaming APIs.
- Offline catalog fallback and device-local rendered-page packages.
- UIKit collection-view reader hosted in SwiftUI:
  - right-to-left and left-to-right paging;
  - vertical continuous reading;
  - automatic/single/double spreads and cover-alone handling;
  - direction-aware wide-page splitting;
  - automatic border crop;
  - pinch and double-tap zoom;
  - brightness overlay, page slider, bookmarks, status-bar control, keyboard navigation, prefetch, and bounded caches;
  - next/previous Komga book transitions.
- Debounced, persistent Komga progress writes with one-based conversion, last-page completion, newest-checkpoint conflict resolution, deliberate rewind support, exit/background flush, and exponential retry. Komga is authoritative across devices.
- Manual per-book Mark Read and Mark Unread actions that wait for Komga acknowledgement and report success or failure.
- Background page downloads with four connections per host, pause/resume/cancel, Wi-Fi-only configuration, file protection, and iCloud-backup exclusion.
- AniList implicit OAuth and MyAnimeList OAuth with PKCE, tracker search/link previews, both tracker formulas, and queued outbound updates only after Komga acknowledges completion.
- Split SwiftData storage: CloudKit-eligible user metadata and device-local caches, downloads, and pending queues.

## Local configuration

1. Install XcodeGen if needed: `brew install xcodegen`.
2. Copy `Config/Personal.xcconfig.example` to `Config/Personal.xcconfig`.
3. Fill in your Apple development team, unique bundle identifier, and optional tracker client IDs.
4. Configure the OAuth providers with these callback values:
   - AniList redirect URL: `komgareader://oauth/anilist`
   - MyAnimeList redirect URL: `komgareader://oauth/mal`
5. Generate the project with `xcodegen generate` and open `KomgaReader.xcodeproj`.
6. Select your personal team. Xcode should create the private CloudKit container named `iCloud.<your bundle identifier>`.

The application also works if CloudKit or iCloud Keychain is unavailable. Secrets are never stored in SwiftData.

## Komga setup

- Komga 1.25+ is required.
- The user must have the `PAGE_STREAMING` role.
- Enter an existing API key, or use email/password once so the app can create a device-specific API key. The password is not retained.
- Public hosts must use trusted HTTPS. Local HTTP is accepted but exposes the API key and reading activity to other devices on the LAN.

## Build and verification

```sh
xcodegen generate
DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer \
  xcodebuild -project KomgaReader.xcodeproj \
  -scheme KomgaReader \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath DerivedData \
  CODE_SIGNING_ALLOWED=NO build-for-testing
```

The unit suite covers URL policy, Komga DTOs, zero/one-based progress conversion, conflict resolution, intentional regressions, reader page planning, and tracker formulas.

## Additional hardening still required

The app is in active personal TestFlight testing against the target Komga instance. Remaining high-value validation work includes tracker token expiry/refresh behavior, background transfer relaunch on physical devices, two-device CloudKit metadata conflicts, 500-page memory profiling, thumbnail scrubbing, and automatic beyond-last-page cross-book advancement.

The generated `.xcodeproj` is checked in for convenience; `project.yml` remains its source of truth.
