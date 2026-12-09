<p align="center">
  <img src="Tsundoku/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="Tsundoku app icon: a calico cat asleep on a stack of four books whose spines spell つんどく" width="160">
</p>

<h1 align="center">Tsundoku</h1>

<p align="center">
  A native books, manga and comics reader for <a href="https://www.kavitareader.com">Kavita</a>, on iPhone and iPad.
</p>

Tsundoku (積ん読) is the Japanese word for buying books and letting them pile up
unread. The app is written in Swift 6 and SwiftUI, targets iOS and iPadOS 26
or later, and needs Kavita 0.9.0.2 or later. Your Kavita server is the source
of truth for reading progress, so you can move between Tsundoku, Kavita's web
reader and other devices without losing your place.

Version 1.0 was submitted to the App Store in September 2026. Development
builds (currently version 1.4) go to testers through TestFlight.

## Features

### Library

- Several Kavita servers at once, with a menu that shows all libraries or one
  library from any server, and a default library per screen.
- Home with pinned series, Continue Reading, Recently Updated, history and
  downloads.
- Series, collections, reading lists and search, with an A–Z index and a
  choice of covers per row.
- Cached catalogs stay on screen while a refresh runs or the server is
  unreachable. Pull down to refresh.
- Themes, a Light/Dark choice and, on iPad, a centered tab bar that always
  stays expanded.

### Reading

- Manga and comics (image archives and PDFs): right-to-left and left-to-right
  paging, vertical continuous scrolling, two-page spreads with cover-alone
  handling, wide-page splitting, border crop, pinch and double-tap zoom, page
  thumbnails, bookmarks, Live Text, keyboard shortcuts and swiping straight
  into the next chapter or volume.
- EPUB: paged or scrolling layouts, two columns on a wide iPad, sections and
  table of contents, bookmarks, themes including true black, fonts (including
  the bundled Libron), type size, line height, margins and saved presets.
  Positions are stored as Kavita-compatible locators, so a book resumes at the
  same paragraph on every device.
- Reader settings are kept per series or globally, and can sync through
  iCloud.

### Progress and sync

- Progress is written back to Kavita quietly while you read, with a durable
  queue that retries after a lost connection or a relaunch. Closing the reader
  confirms the final position.
- Mark Read and Mark Unread report success or failure every time.
- iCloud syncs servers, appearance, pins, history and reading statistics, and
  optionally reader settings. Credentials sync through iCloud Keychain. Each
  can be switched off per device.

### Offline

- Background downloads of image books, PDFs and EPUBs, with storage controls
  and a Live Activity on the Lock Screen and in the Dynamic Island.
- Downloaded books open and track progress without a connection, and sync
  when it returns.

### Tracking and system integration

- AniList and MyAnimeList: sign in, automatic matching with manual overrides,
  and chapter or volume progress sent after Kavita accepts it.
- Home Screen widgets for Continue Reading and reading statistics, drawn in
  the app's theme, plus Lock Screen widgets and a Control Center control.
- Shortcuts, Siri and Spotlight can search the library and open a series where
  you left off.

## Connecting to Kavita

- Enter your server URL with a username and password. Tsundoku uses the
  password once to create a Kavita Auth Key and keeps only the Auth Key, in
  the Keychain. You can also paste an existing Auth Key or your Kavita OPDS URL.
- Public servers must use trusted HTTPS. Plain HTTP is accepted only for
  local network addresses, and exposes your credentials and reading activity
  to that network.
- Secrets are never stored in SwiftData, download packages, cached HTML or
  logs.

## Privacy

Tsundoku collects no data. It connects only to the servers you configure and,
if you enable them, iCloud and your tracker accounts. See the
[Privacy Policy](PRIVACY.md).

## Building

1. Install XcodeGen 2.45.3: `brew install xcodegen`.
2. Copy `Config/Personal.xcconfig.example` to `Config/Personal.xcconfig` and
   fill in your Apple development team, a unique bundle identifier and, if
   you want trackers, your AniList and MyAnimeList client IDs. Register the
   callbacks `komgareader://oauth/anilist` and `komgareader://oauth/mal`.
3. Run `xcodegen generate` and open `Tsundoku.xcodeproj`. Xcode creates the
   CloudKit container `iCloud.<your bundle identifier>` for your team.

`project.yml` is the source of truth; the generated project is checked in and
CI fails if the two differ. The bundle ID, CloudKit container, Keychain
namespace, background identifiers and OAuth callback scheme keep their
original `KomgaReader` names so that upgrades keep their data.

Run the unit tests on an iOS simulator (pick one from `xcrun simctl list
devices`):

```sh
xcodebuild test -quiet \
  -project Tsundoku.xcodeproj \
  -scheme Tsundoku \
  -destination 'platform=iOS Simulator,id=<simulator ID>' \
  -only-testing:TsundokuTests \
  CODE_SIGNING_ALLOWED=NO
```

The live Kavita test is skipped unless you pass `KAVITA_LIVE_URL` and
`KAVITA_LIVE_AUTH_KEY` as build settings. It restores the book's read state
afterwards, even when an assertion fails.

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md) for the branch and TestFlight workflow,
including how to contribute without a Mac, and [AGENTS.md](AGENTS.md) for the
design rules, reader invariants and progress-sync rules the app depends on.
This repository is public: never commit credentials, keys, certificates or
`Config/Personal.xcconfig`.

## License

Tsundoku is licensed under the [GNU General Public License v3.0](LICENSE). The
bundled Libron font is under the SIL Open Font License; its notice is in
`Tsundoku/Resources/Fonts`.
