# Tsundoku agent handoff

This is the authoritative onboarding document for coding agents working in
this repository (checked out at `/Volumes/Samsung 2TB/AI/tsundoku`). Read it
before changing the project.

## Product and user expectations

Tsundoku is a personal, native Swift 6/SwiftUI books, manga, and comics reader
for iPhone and iPad. It targets iOS/iPadOS 26+ and Kavita 0.9.0.2+.
The active Kavita server is the source of truth for reading progress. The intended
experience is comparable to Tachimanga's core reader, without third-party source extensions.

The user is actively testing through TestFlight and normally expects a requested
fix to be implemented, verified, assigned a new build number, signed, and
uploaded. State clearly when a build is merely local versus uploaded. Do not
release App Store versions without Ram's instruction; version 1.0 was submitted
for public release on Ram's instruction on 2026-09-26. Since build 86 the user
also distributes builds to an external TestFlight group, so do not export with
`testFlightInternalTestingOnly`.

Important UX preferences established through testing:

- Preserve reader settings across app updates and launches.
- Settings has four per-device iCloud sync switches. Reader Settings starts
  off and covers Manga & Comics and EPUB defaults, per-series overrides,
  and EPUB presets. The reader uses iCloud key-value storage and keeps the
  existing CloudKit records for compatibility. Appearance, Home Layout and
  Enabled Servers start on. Home Layout (`HomeLayoutSyncPolicy`, key-value
  key `homeLayout.v1`) shares the Home sections' order and visibility; the
  newest edit wins, and a device that never edited its layout adopts the
  shared one without publishing the default. Reading statistics combine daily totals from all devices.
  Settings > iCloud Sync > Sync Now runs the foreground reconciliation
  immediately, republishes recent totals and requests iCloud delivery.
  The status shows "Last synced" from `lastCloudSyncAt` (a successful
  Sync Now or automatic foreground check) or reader settings moving,
  whichever is newer; before build 192 it showed only reader settings, so
  Sync Now left it stale. Sync Now runs in an unstructured task and
  finishes after the page closes. CloudKit and Keychain delivery still
  depend on the system.
- A normal cold launch opens Home. Returning to the running app keeps the
  reader open. Reading progress persists independently of the presentation.
- Reader page content stays neutral; reader chrome must remain dark and legible
  regardless of the page artwork.
- Reader taps: Tap edges to turn pages starts on for both readers. With it off,
  paged edge taps toggle controls like a center tap. Swipes still turn pages. A center
  tap toggles chrome. Single taps in vertical mode must never move position.
  Each reader has an opt-in Double-tap to advance setting for vertical mode.
  It uses the next manga page (replacing double-tap zoom) or the EPUB
  page turn. Paged modes ignore the saved switch.
- In-reader content-server checkpoint writes are silent. Show a sync toast only
  for the final checkpoint after leaving the reader.
- Manual Mark Read/Mark Unread actions always show completion or error toasts.
- Library/catalog data should remain visible from cache during refreshes.
- Covers use a consistent manga-cover aspect ratio and crop to fill.
- iPad uses the native bottom tab bar, never the system's top tab bar or
  leading sidebar. Appearance > Keep Tab Bar Expanded (device-local, on by
  default on iPad, off on iPhone) chooses its layout. On iPad, on means one
  centered bar that never shrinks, with Search as its last tab
  (`AppTabLayout.searchRole` drops the `.search` role); off means the
  system layout: tabs on the left, Search floating at the far right, and
  the bar shrinking on scroll. On iPhone the setting only stops shrinking,
  and Search keeps the system's separate search button.
- The tab bar's glass selector swells and rises briefly after a long jump
  (for example Home to Settings). That is the system's iOS 26 animation:
  recordings for build 168 showed the same lift into Downloads and an idle
  main thread, so it is not caused by the destination screen.
- Tab root screens (Home, Library, Downloads, Settings, and Search)
  hide the navigation bar and draw their own large
  title row (`TabRootHeader`, applied with `tabRootNavigation(_:)`), so no
  empty bar row sits above the title. Controls sit at the trailing end,
  level with the title: Downloads' Select/Done. `StatusBarScrim` keeps the theme texture behind the status
  bar and compact title while fading scrolling content. Once the large title scrolls away,
  `tabRootCompactTitle(_:)` shows a small centred title at the top, as the
  system bar did. Pushed screens keep the system navigation bar.
  All refresh gestures (Home, Library, folder series, readlist books and
  iCloud Sync) use `pullToRefresh(_:)` with the same 120-point overscroll
  threshold at release (`PullToRefreshPolicy`). Reader pulls are independent.
  Search owns a persistent field above the keyboard or tab bar on both
  devices, independent of the tab role. Each Search tab activation focuses
  the existing query. Only a new system search request replaces the text.
- Below the title, Library has one row: the library menu on the leading
  side, a Sort By menu next to it in Series, and the
  Series/Authors/Genres/Collections/Readlists menu on the trailing side,
  both `CatalogMenuLabel` capsules. Downloads' row has the library menu
  and, trailing, a subtle caption of the storage used. Neither row has a
  band of colour behind it (Ram removed it); the rows sit on the page
  background. The row spans the full width. Only the catalog below it
  reserves the A–Z index column, and the index starts below the row. The
  catalog reserves 18 points (`LibraryAlphabetIndex.reservedWidth`), so
  covers sit 4 points from the 30-point index column. Downloads uses the
  same index and spacing, and sorts downloaded series like the Library
  (ignoring a leading "The", "A" or "An").
- The index (`LibraryAlphabet`) files a title under its first letter with
  accents removed (Æ, Ø, Œ, Ł, Đ also map to A–Z) and everything else
  (digits, symbols, Japanese and other scripts) under "#". Every indexed
  list (series, authors, genre/author folders, collections, readlists,
  downloads) sorts by that letter first, "#" before A, then
  `localizedStandardCompare` (`LibraryAlphabet.compare`); plain
  `localizedStandardCompare` put non-Latin titles after Z, so "#" jumped to
  the end. Entries without a name (uncredited series in Author order, kept
  last) have no letter. A letter with no entries goes to the next letter.
  A jump that lands on the list's first entry (the first letter, or "#"
  with no "#" titles) scrolls to `LibraryAlphabet.topAnchor` at the top of
  the page, so the title and menus show and nothing is left above.
- Library and Downloads choose what they show with one menu,
  `LibraryFilterMenu` (`library.libraryMenu`, `downloads.libraryMenu`):
  All Libraries, then each server's libraries in a section named after
  the server (no section names with one server). Its label is All
  Libraries, the library (with " · server" when there are several), or
  "All on <server>" when a Settings default or a vanished library selects
  a whole server. It replaced the bubble selector of builds 158–171 and
  the two menus of build 172. Library and Downloads keep the filter
  chosen this session in `AppState.sessionCatalogFilters` (not persisted;
  `CatalogSessionFilterPolicy`), so returning from a pushed screen or
  another tab keeps it; a launch or a changed default opens on the
  Settings default. There is no refresh button: pull down on the page
  instead. Both screens use the Settings default server, with separate
  "Default library" and "Default downloads library" settings. A download's
  library is its book's `remoteContext.libraryID`, or its series' cached
  library for older downloads stored without one.
- Library > Series > Sort By offers Title (default) and Author (by surname).
  The latter orders the flat grid and alphabet index by the first credited
  writer, then title, with uncredited series last. The sort is device-local.
  Kavita omits credits from the series list, so author sort loads all pages
  and caches writer lookups for a day. Pull to refresh bypasses that cache.
  Title order ignores a leading "The", "A" or "An", including in Kavita's
  sort names (`SeriesCatalogOrdering.effectiveTitle`); Kavita's pages keep
  the article, so Library > Series loads every page in both sorts. Both
  sorts share one `SeriesGrid`, so changing the sort animates
  (`LibrarySortAnimation`): covers moving up to three rows glide, and
  farther ones get a new identity (`identityEpochs`) and fade, because
  sliding covers across hundreds of rows left the screen blank mid-way.
- Search also matches authors: Kavita's search returns matching people
  (`persons`, with empty `roles` and loose matching, so "oda" finds
  "Ellis O. Day"). `CatalogSearchRanking` keeps up to four whose name or
  alias contains the query, loads their series through the writer filter,
  and mixes them with title matches by match strength (exact, prefix, word
  prefix, contains); author matches show the author on the card.
  Library > Authors and Genres are folder views. Kavita metadata
  supplies the folders. All Libraries merges normalized names, keeping
  membership IDs per server. Opening a folder uses the corresponding
  writer or genre filter alongside the selected library in Series/all-v2.
- Settings > Appearance > Covers per Row (`SeriesGridColumns`,
  `catalog.gridColumns`, device-local) sets the column count of every
  `SeriesGrid` (Library, Downloads, Search, collections, readlists and
  the loading skeleton): 1–3 on iPhone (default 2) and 1–6 on any iPad
  (default 4). A stored count above the device's limit is clamped.
- Home: section headers sit `HomeLayout.headerSpacing` (16) above their rows;
  sections are 28 apart. Downloads is a Home row. Continue Reading marks
  downloaded content with a badge below the unread count (`HomeDownloadIndex`).
- Home's sections (`HomeSection`) are user-ordered and can be switched off
  (`HomeLayoutConfiguration`, stored as `home.layout.v1`, with its change
  time in `home.layout.v1.modifiedAt`, synced while Home Layout sync is on;
  an empty value is the default order). Edits go through
  `AppState.saveHomeLayout`. The Edit/Done glass button in the
  Home header turns the page into `HomeLayoutEditor` in place: one row per
  section with a switch, dragged by its grip or anywhere after a short
  press. Rows keep one fixed view order and only their offsets follow the
  layout, and drags use global coordinates; reordering the views or using
  local coordinates cancels the drag after one slot. A section added in a
  later build goes to its default place in a stored layout. Hidden sections
  still load (Continue Reading feeds the widgets). The Reading Stats section
  (`HomeReadingStatsCard`, all reading) shows today against the goal, the
  streak and this week's bars, and opens Reading Statistics. Reading
  Calendar (this month) and Activity (`HomeReadingHeatmapCards.swift`: a
  GitHub-style map of as many recent weeks as fit, ending with this week)
  are optional sections added in build 187, off by default
  (`HomeSection.hiddenByDefault`, also for layouts stored before them);
  both open Reading Statistics.
- A Continue Reading card shows the book its play button opens (cover and
  title, `CardTitles`): this device's last unfinished book, else Kavita's
  continue point (`ContinueReadingBookPolicy`, `ContinueReadingRefreshPolicy`).
  Cover progress bars (`ReadingProgressPolicy`) read 100% only when complete.
  A series of one book shows that book (`SingleBookPresentation`).
- Continue Reading (Home and the widgets) lists the most recently read
  series first (`HomeSyncPolicy.recentFirst`). A series' time is the newer
  of Tsundoku's own reading from any device and Kavita's `LatestReadDate`
  (`Series.lastReadAt`), which includes KOReader and the web reader.
  Kavita sends that date on the server's clock with no zone;
  `KavitaServerClock` converts it with the server's offset, learned once
  per client from the chapter at a series' continue point
  (`api/Series/chapter` carries both `lastReadingProgress` clocks;
  `continue-point` leaves them empty). Without the offset the date is
  unknown and the series follows the dated ones. The rail re-sorts on
  every refresh; cards no longer hold their places. The widget moves a
  series read since Home last published to the front.
- Test primarily on the newest iPhone simulator (iPhone 18 once its iOS 27.2
  runtime is installed; iPhone 17 Pro until then) and an iPad mini. The iPhone
  Duo serves only a small share of users, so it is a secondary check, never the
  main device.

## Current state

- Version 1.4.1. The latest TestFlight build is 215 (2027-01-01), on
  `ram/status-bar-texture`. Build 214 from `ram/new-themes` was submitted for App Review. Builds 209–213 shipped from `ram/series-description`. Builds 203–208 shipped from `ram/reader-gestures`. Build 202 shipped from `ram/vertical-last-page`. Builds 200–201 shipped from
  `ram/ipad-mini-widgets`. Builds 185–199 shipped from `ram/home-layout`
  (customizable Home with a Reading Stats section in
  185; Continue Reading ordered by most recent reading from any app in 186;
  Home Reading Calendar and Activity sections and widgets in 187;
  Settings menu pickers following a theme switch in 188, chart alignment,
  Sync Now and Library folders in 189, surname sorting and catalog menu in 190; animated sort, article-free
  title order and author search in 191; Home layout sync and the
  last-synced time in 192; review fixes in 193; the Search field and
  120-point pulls in 194; scrolling performance in 195 to 197; the
  alphabet index's top and "#" in 198; trimmed Settings footers in 199),
  branched from build 184 on
  `ram/page-gap-stats-sync`: builds 177–184 (Books/Manga split with EPUB
  words, live page gap, the
  statistics sync fix, historical/editable Reading Statistics, the calendar
  widget, paged charts, period-sensitive Activity heatmaps, the pinned
  period picker, the calendar/Activity toggle card, larger widgets and
  review fixes). Before that, `ram/library-dropdowns`
  had builds 164–174 (iCloud key-value reader
  settings, the iPad tab bar option, tab root headers with pull to
  refresh, the library menu and Covers per Row). Builds 158–163 (multiple
  Kavita servers, themed widgets, per-device iCloud sync switches) were
  merged in PR #3.
- Build notes: the history through build 163 is in
  `docs/builds/history-to-163.md`. For each new build, add
  `docs/builds/<BUILD>.md` (what changed, how it was verified, whether it
  was uploaded and to which group) and summarize it in the PR description.
  Do not add per-build paragraphs to this file; two contributors editing
  the same lines cause merge conflicts.
- App Store Connect Apple ID: `6791371915`.
- Bundle ID: `com.kramji12.KomgaReader`.
- Apple team: `Y6MB8N45Y8`.
- CloudKit container: `iCloud.com.kramji12.KomgaReader`.
- `project.yml` is the project source of truth; the generated
  `Tsundoku.xcodeproj` is checked in and must match it. Run `xcodegen
  generate` (XcodeGen 2.45.3) after changing `project.yml` or adding files;
  CI fails if the committed project differs. Legacy bundle, CloudKit,
  Keychain, background-session/task, and OAuth identifiers retain their
  KomgaReader-era values so upgrades preserve identity and user data.

## Repository, branches, and releases

- The only working repository is GitHub `KiranTheRam/tsundoku` (`origin`),
  and it is **public**: every pushed commit is published immediately. The
  private Forgejo repository is retired. Do not push to, fetch from, or
  change it; the `forgejo` remote in older checkouts is stale. Its history
  differs from GitHub's (two App Store Connect screenshots were filtered
  out of GitHub), so never push Forgejo commits to GitHub.
- Never commit credentials, Auth Keys, API keys, `.p8`/`.p12` files,
  provisioning profiles, `Config/Personal.xcconfig`,
  `Config/AppStoreConnect.env`, the `*_creds.txt` files, or screenshots of
  App Store Connect, Apple account, or other personal account pages.
  Enable the gitleaks pre-commit hook in each clone (`brew install
  gitleaks; git config core.hooksPath .githooks`); CI also scans the full
  history on every pull request. Already public: the Kavita hostname,
  team ID, bundle ID, App Store Connect app ID and the commit author email.
  Screenshots under `Integration/` show test fixtures and pages from
  commercial books and manga.
- Branches: Ram's agents work on `ram/<topic>`, the contributor on
  `dev/<topic>`. Commit as you go and push the working branch to `origin`.
  `main` is protected: changes arrive by pull request, CI must pass, and
  only Ram merges.
- Build numbers are not committed (`project.yml` holds a placeholder `1`).
  Every archive uses the next number free in App Store Connect
  (`swift Scripts/asc.swift next-build-number`), so local and CI builds
  never collide. A build Apple is still processing after upload is not
  counted yet, so while one is processing pass the next number with
  `--build N`: on 2026-12-15 a second run took the processing build's
  number, and its first step deleted that build's archive. The marketing version (`MARKETING_VERSION`) is committed
  and changes only on Ram's instruction.
- TestFlight groups: Ram's local builds go to his internal group ("Ram")
  through `Scripts/testflight-local.sh`. Contributors push to their own
  branch prefix and `.github/workflows/testflight.yml` builds on a GitHub
  macOS runner and sends the build only to their internal group: `dev/**`
  to "Collaborator" (Jivan) and `slimjim/**` to "slimjim". The manual
  workflows "Send a build to Jivan" and "Send a build to slimjim"
  (`send-to-*.yml`, sharing `distribute-build.yml`) add an existing build to
  that group without rebuilding, so the two can test each other's work. No
  group receives builds automatically. Sending a build to the external
  group (dokusha) or submitting to the App Store happens only on Ram's
  instruction, using a build that is already uploaded.
- Every build uses the same bundle ID, iCloud container and Kavita
  servers. A contributor build installed on Ram's device replaces his build
  and uses his real data. Changes to CloudKit-backed SwiftData models need
  Ram to deploy the schema to production in CloudKit Console before the
  build ships (production schema changes are permanent), and must stay
  additive so installing an older build cannot corrupt the stores.
- Contributors without a Mac: see `CONTRIBUTING.md`.
- The annotated Forgejo-only rollback tag
  `checkpoint/pre-code-review-2026-08-25-build-65` (commit `0f7300e`) is
  not on GitHub.

## Security and live services

- The user's real Kavita endpoint is `https://kavita.kirantheram.com`.
- Credentials and API keys are deliberately not documented here or committed.
  The user supplied credentials in an earlier private conversation, and some
  existing simulator installations already have a device API key in Keychain.
  Ask the user if fresh authentication is necessary.
- Never print, commit, or add Kavita Auth Keys,
  tracker secrets, Apple tokens, or Keychain contents to onboarding files or logs.
- `kavita_creds.txt` is local-only, ignored by Git, and must never be modified,
  printed, or committed. Read individual values without echoing them when a live
  validation is explicitly authorized.
- `Config/Personal.xcconfig` is gitignored and contains personal signing and
  tracker values. Do not expose its values. Use
  `Config/Personal.xcconfig.example` when documenting setup.
- Live Kavita testing is authorized. Avoid bulk or destructive changes. Restore
  and report any reading-state changes. The server
  has EPUB, image/archive Manga, and Comics for live coverage; it still has no
  representative PDF content, so PDF retains deterministic unit coverage.
- AniList and MyAnimeList OAuth, automatic matching, progress-conflict no-write
  gates, and one explicit acknowledged AniList update were validated with
  dedicated test accounts on 2026-10-01. Workstream 04's independently optional
  chapter/volume payloads have not had real-provider readback; that and token-
  expiry behavior remain reserved for workstream 06. Do not broaden live tracker
  writes beyond an explicitly authorized validation.

## Architecture map

Start with these files:

- `Tsundoku/App/TsundokuApp.swift`: app entry, dependency injection,
  scene-phase background progress flush, background URLSession callback.
- `Tsundoku/App/AppState.swift`: active server/profile, shared services,
  preferences, CloudKit account status, cache refresh helpers.
- `Tsundoku/UI/RootView.swift`: iPhone/iPad shells and custom navigation bar.
- `Tsundoku/Networking/KavitaClient.swift`: Kavita REST transport, catalog,
  prepared EPUB, covers, lists, adjacency, and progress endpoints.
- `Tsundoku/Networking/KavitaDTOs.swift`: Kavita wire models, domain mapping,
  date parsing, format mapping, and zero/one-based progress policy.
- `Tsundoku/Networking/ServerClient.swift`: Kavita facade and
  server ownership checks used outside networking.
- `Tsundoku/Services/TrackerSyncEngine.swift`: authoritative tracker snapshot
  evaluation, reconciliation, durable mutation ordering, and acknowledgement.
- `Tsundoku/Trackers/TrackerClients.swift`: AniList/MAL search, entry, typed
  statuses, and independently optional progress fields.
- `Tsundoku/UI/TrackerLinkView.swift` and `TrackerSettingsView.swift`: explicit
  chapter/volume rules, previews, and mapping/progress review surfaces.
- `Tsundoku/Reader/ReaderScreen.swift`: reader SwiftUI state, live Kavita
  resume fetch, reader preferences, exit checkpoint.
- `Tsundoku/Reader/ReaderCollectionController.swift`: UIKit collection reader,
  layout, paging/scrolling, taps, realtime visible-page reporting, preloading.
- `Tsundoku/Reader/EPUBReaderScreen.swift`: controlled WKWebView EPUB reader,
  TOC/settings/bookmarks, XPath resume, and authenticated/offline resources.
- `Tsundoku/Reader/EPUBDocument.swift`: EPUB sanitization, CSP wrapping,
  resource rewriting, and offline package manifest.
- `Tsundoku/Services/ProgressCoordinator.swift`: durable progress queue,
  conflict resolution, background flush, toasts, manual read/unread operations.
- `Tsundoku/Services/PageLoader.swift`: page transfers and decoded/data caches.
- `Tsundoku/Services/DownloadManager.swift`: background downloads and packages.
- `Tsundoku/Persistence/AppModelContainer.swift`: split SwiftData stores.
- `Tsundoku/Persistence/PersistentModels.swift`: CloudKit and local models.
- `Tsundoku/UI/SeriesDetailView.swift`: volume/chapter rows, downloads, visible
  action menus, manual Mark Read/Mark Unread.
- `Tsundoku/UI/Shared/ProgressSyncToast.swift`: progress/manual-status toast UI.
- `Tsundoku/Trackers/`: AniList/MAL OAuth and clients.

Shared services are `@MainActor @Observable` objects injected through the SwiftUI
environment. The reader deliberately uses a UIKit `UICollectionViewController`
inside SwiftUI for predictable paging, continuous scrolling, zoom, prefetch, and
memory behavior.

## Persistence and synchronization invariants

There are two SwiftData configurations:

- CloudKit-backed (`cloudKitDatabase: .automatic`): server profiles without
  secrets, preferences, bookmarks, history metadata, and tracker links.
- Device-local: catalog cache, pending content-server progress, retained resume
  checkpoints (including EPUB XPath), downloads, and tracker mutations.

Do not reintroduce the removed local-only fallback for the CloudKit store. The
app now exposes iCloud availability in Settings instead of silently disabling
CloudKit. The archive must retain the iCloud container, iCloud key-value store,
and remote-notification entitlements.

Server profiles, app appearance when enabled, home pins/activity, per-series tracker links,
user-entered tracker Client IDs, and daily reading-statistics
buckets also have small, versioned, synchronizable Keychain mirrors.
These mirrors bridge cases where CloudKit and Keychain import on different
schedules after reinstall/reset. A device with no
local setup must never seed an empty mirror; only explicit Erase Everywhere may
write an empty deletion snapshot.

Each device stores only its own reading-statistics bucket in the CloudKit
store. Other devices' buckets read from the Keychain mirror stay in memory;
up to build 176 they were written into the store, which made duplicates of
the owning device's bucket, so `recordReadingAdvance` counts on from the
largest copy and deletes the rest. The whole history stays in memory
(`ReadingHistory`); only the Keychain mirror is trimmed to 32 days. Buckets
carry optional reading time, hourly pages and per-book tallies (from build
178). From build 184 `pages` counts only the image reader (manga, comics,
PDFs); the EPUB reader records `words` (with `hourlyWords`, and
`bookSeconds` as the EPUB part of `seconds`; EPUB tallies carry `words`).
Words come from each section's prepared HTML (`EPUBWordCount`) and the
settled position within it (`EPUBWordProgress`: forward within a section
or into the next one; jumps and moving back add nothing). Every device
shows words as pages of its own size (`EPUBPageEstimate`: the screen in
portrait, one column, with its EPUB reader defaults), so page counts for
books differ between devices while the words behind them are shared.
EPUB sections counted in `pages` before build 184 stay under Manga &
Comics. Reading Statistics has an All / Manga & Comics / Books picker at
the top (`ReadingScope`, `stats.scope`, device-local); the daily goal
applies to All only. Manual edits are one shared bucket per day with the
`adjustment` device ID (`pages` for Manga & Comics, `words` for Books;
editing one kind keeps the other's); the newest edit wins, and a day's total is the device sum plus
the adjustment, never below zero. Adjustment IDs use the editing device's
local midnight, so `ReadingHistory` keeps only the newest adjustment that
falls on a day (edits from two time zones never add up). The Keychain mirror and the
iCloud key-value copy (readingStatistics.recent.v1) carry recent counts
and seconds only (`mirrorCopy` drops hourly and
per-book detail, which syncs through CloudKit); with equal pages and
seconds a detailed copy beats a mirror copy. The daily goal is the
`readingStatisticsGoal.v1` preference record. Reading time comes from
`ReadingTimeMeter`: gaps between a reader's position reports count up to
five minutes, and readers end the session on close, opening reader
settings or leaving the foreground. A gap across midnight saves the part
before midnight to the earlier day. There are no reading notifications or reminders (Ram's
choice). Debug builds launched with `-sampleReadingStatistics` add a year
of sample reading in memory, never saved or mirrored, for UI checks.

Content-server progress rules:

1. On reader open, fetch both the live book/progress and its manifest. A live
   server checkpoint wins over CloudKit/local history. A newer unacknowledged local
   pending checkpoint may win until it is sent. Resume and sync share the
   pending-checkpoint ordering policy. For image readers the comparison
   appears only when an undated live in-progress page differs from retained
   local progress and there is no queued checkpoint to resolve the order.
   Offline resume uses the local position before cached catalog metadata.
2. Internal normalized positions are one-based. Kavita uses a raw zero-based
   page index and `pageNum == pageCount` for completion.
   Keep meaningful Kavita timestamps for raw-zero unread/reset responses.
3. The initial reader restore updates visible UI but is **not** a settled reading
   event and must not write progress or show a toast.
4. Settled in-reader page changes are saved locally and synced with a two-second
   debounce, silently. EPUB section navigation saves when the new section is
   presented. If the scene becomes inactive or backgrounds during a user's
   scroll or page turn, save the latest reported position silently and try to
   flush it. Initial restore, layout changes, and scrub previews do not count.
5. Both readers submit checkpoints through the same coordinator. Explicit
   Close is the only automatic progress operation that requests a toast. It
   flushes existing pending progress or confirms the position without a write
   when there is no new reading. Close preserves the observation time and
   completion of an already saved position. The confirmation distinguishes
   a durable local save during a provider cooldown or sync failure, a local
   persistence error, and a different newer server position. Presentation
   disappearance or viewport resizing is not a reader exit.
6. Pending mutations survive launch and retry with backoff. Returning to the
   foreground resumes the active provider's queued retries. A background flush
   can replace a debounce timer and waits for a provider write already in
   progress for the same book.
7. Kavita accepts a direct raw page regression.
8. A newer server checkpoint beats an older local checkpoint; a newer local
   checkpoint can move forwards or backwards. Do not restore the old “furthest
   page wins” behavior. If a write completes after a new checkpoint is queued
   for the same book, retain its acknowledgement with that queue entry. A
   matching provider position and timestamp inside the acknowledged request
   window represent the superseded local write.
9. Manual Mark Read/Mark Unread cancels stale pending progress for that book,
   awaits the active provider, refreshes the row, and shows a dedicated
   success/error toast.
10. EPUB checkpoints carry Kavita-compatible XPath `bookScrollId` locators. The
    initial locator restore is not a settled reading event and must not write.
    EPUB page counts represent sections: reaching the final section cannot infer
    completion. Honor the reader's explicit completion decision. A deliberate
    forward action beyond the final rendered page confirms a short final section;
    opening, resizing, and Close alone cannot confirm a zero-scroll final spread.
    For one-section Kavita EPUBs, an unread response can lack a usable locator.
    Keep a device-local partial locator until a newer server reset or completion.
    Downloaded EPUBs use cached book progress as the offline fallback when
    there is no pending checkpoint, saved position, or history.

Reader layout invariants:

- RTL units are reversed, but page identity remains chronological.
- Do not report visibility until initial collection layout and positioning finish.
- In vertical mode, sample the current page near the top reading line to avoid
  skipping short pages. When the user reaches the bottom of a scrollable
  book, including a pull into the next book, use the final page even if it
  is too short to reach that line. Restore and resize remain silent.
- Opening a vertical or RTL reader must not accidentally write the last page.
- Paged preloading keeps two pages behind and six pages ahead. Vertical
  continuous preloading keeps three pages behind and ten pages ahead, and the
  entire window is decoded and display-ready off the main thread.
  `ReaderPreloadWindow` requests newly entering pages and rechecks the three
  closest units in each direction for eviction. Retrying the whole window
  on each turn thrashes the 256 MB cache on large color pages.
  `PageImageBudget` evicts distant units before the next visible page when
  the window exceeds either limit. NSCache still responds to memory pressure.
  Cells reuse
  their image views and display prepared cache hits synchronously.
- At a manga book boundary, forward overscroll/swipe and edge/keyboard page-turn
  requests continue into the next book; the equivalent reverse gesture can
  return to the previous book. An in-reader forward transition always enters
  the first page and a backward transition always enters the final page; only
  fresh opens from app surfaces restore saved progress. Debounce duplicate
  boundary requests, keep the outgoing page visible while an uncached adjacent
  manifest loads, and gate all old-controller page callbacks by their hosted
  book ID. Animate the incoming reader in the semantic reading direction,
  identify the destination with the Chapter/Volume transition card, and retain
  the outgoing book as the immediate reverse destination.
- EPUB reader edge taps paginate only in paged mode; scrolling-mode single taps only
  toggle dark chrome. Paged EPUB also supports horizontal swipes and its bottom
  arrows turn rendered pages, crossing spines only at page boundaries. Server
  HTML is sanitized and may load only same-origin resources through the
  `tsundoku-resource` scheme. Preserve percent-encoded Kavita `book-resources`
  file paths and derive response MIME types from their `file` query item.
- EPUB holds and text selections belong to WebKit and its system menu.
  Other taps hit-test links first (`EPUBLinkHitTest`). Kavita internal anchors
  carry `kavita-page`/`kavita-part`; a link tap navigates and never toggles
  chrome or turns the page, even inside the paged edge zones. Relative links
  Kavita could not map open Sections. All WebKit `linkActivated` navigations
  are cancelled (http/https open in the system browser), so a placeholder `#`
  can never jump to the section top. Locators may be XPath or an element id.
- Vertical EPUB and vertical manga show `ReaderBoundaryPullIndicator` in the
  rubber-band gap: a line that bends into a shallow chevron, fully formed at
  the 36-point boundary threshold. A move happens only if the pull is still
  past the threshold at release; easing back cancels (EPUB's quick-release
  fallback also requires outward finger velocity). Vertical manga requests
  the adjacent book from `scrollViewWillEndDragging`; paged modes still move
  mid-drag. Top-edge arrows stay below the top safe area
  (Dynamic Island). Pull values go through `ReaderBoundaryPullModel` so the
  reader body does not re-render per frame.
- EPUB pages pad `.book-content` top and bottom with `--tsundoku-safe-top`/
  `--tsundoku-safe-bottom`, injected before load (`EPUBContentInsets`) and
  updated on rotation, so text never sits under the Dynamic Island.
- `EPUBTypographyNormalizer` treats the most-used block class and its
  same-size variants as paragraphs for size, line height, alignment and
  indent, and rewrites fixed publisher font sizes as rem relative to that body
  size (the root `html` size is the reader's text size). The stored offline
  fragment stays unnormalized; normalization happens when wrapping.
- In-reader settings have one toolbar Save (enabled after an edit) that asks
  This Series or Globally; Discard/Close sits on the leading side.
- EPUB's Black theme uses `#000000` for the page background and `#ffffff` for
  text, overriding publisher-supplied content colors. Keep it distinct from the
  existing softer Dark theme.
- Color-only EPUB theme changes preserve the exact rendered page. In paged mode,
  locator sampling must exclude elements wholly outside the visible horizontal
  column, and the final column's scrollable extent must include its trailing
  margin so every page snaps to an exact viewport multiple.
- Paged EPUB uses app-controlled viewport offsets; keep WebKit's native pan
  disabled in paged mode and snap restores/turns to exact viewport boundaries.
  The user-facing term for an EPUB spine item is “Section.” The bottom bar shows
  the rendered `Page X of Y`, while Reader Options > Sections provides the TOC
  and quick jumps with exactly one current section checked (a locator
  match counts only in the current section, since chapter files can share
  XPaths), even when Kavita
  assigns several TOC entries to the same spine. The bottom layout label opens a
  Paged/Vertical scroll picker. EPUB bookmarks use the current XPath with a body
  fallback before WebKit reports its first location and update the icon
  immediately after persistence.
- EPUB's `twoPageLandscape` preference is included in presets and the existing
  synchronized settings snapshot. It defaults on when decoding older settings.
  Only paged iPad windows at least 700 points wide and wider than tall activate
  two text columns. EPUB chrome counts viewport spreads in that layout; provider
  section/XPath checkpoints remain independent of presentation.
- Manga spread navigation checkpoints the last chronological page displayed,
  independent of physical RTL/LTR ordering. Initial restoration and resizing
  retain the exact original page and remain silent.
- Both reader content surfaces extend through every system safe area while
  reader chrome remains inset and legible. UIKit/WebKit content inset adjustment
  stays disabled so full-screen content is not shortened a second time.
- EPUB presets capture the complete `EPUBReaderPreferences` value and are
  saved with the EPUB defaults. Keep saves and deletes durable on the device
  and publish them to iCloud when Reader Settings sync is enabled. Preserve
  migration from the build-75 preferences-only UserDefaults key and from
  the legacy CloudKit-backed series overrides.
- EPUB's optional Libron font uses four bundled WOFF2 files and its SIL OFL
  notice in `Tsundoku/Resources/Fonts`. Serve only the allowlisted font URLs
  through `tsundoku-font`, retain the system fallback chain, and wait for WebKit
  font readiness before restoring a section's position.
- Manga and EPUB bottom chrome share compact padding/spacing constants while
  preserving 44-point button hit targets.
- The bottom chrome panel extends into the bottom safe area and sits
  `ReaderChromeMetrics.bottomPanelScreenInset(safeAreaBottom:)` from the
  physical screen edge: 17 points on an iPhone in portrait (lowered from
  the tab bar's 21 at Ram's request in build 150) and 15 on iPad and in
  landscape (level with the tab bar; build 150 to 152 used 13 there, which
  a code review flagged as reaching the home indicator), the outer padding
  without a home indicator. The iPhone home indicator's top edge is 13
  points up, so do not go lower without checking it on a device (simulator
  screenshots do not show the home indicator). The chrome is
  hosted in `ReaderChromeLayer`, which ignores the top and bottom safe
  areas outside the chrome's show/hide transition; the panels position
  themselves from the root view's insets. Do not move that
  `.ignoresSafeArea` back inside the transitioned view: SwiftUI then lays
  the chrome out within the safe area for the whole animation and the bars
  visibly jump into place.
- `readerChromePanel()` is a slightly translucent near-black panel (90%
  black, a white hairline and a soft shadow). Builds 150 and 151 tried
  Liquid Glass there; Ram reverted it in build 152 and asked for a little
  less transparency than the original 82%. The two chrome bars pass
  `followsScreenCorners: true`, which draws a `ConcentricRectangle` with
  `DesignTokens.readerPanelCornerRadius` (18) as the minimum, so corners near
  a screen corner follow the display and the rest stay 18; banners, pills,
  the page grid header and other panels keep an 18-point rounded rectangle.
  Both bars use `ReaderChromeMetrics.panelSideInset(safeAreaBottom:)`
  horizontally, the bottom gap with a minimum of 16, so on an iPhone in
  portrait the concentric curve stays even. `ConcentricRectangle` resolves
  from the panel's laid-out frame, so its radius changes when a bar moves.
  The panel's tap catcher keeps an 18-point rounded hit shape so near-miss
  taps by the larger drawn corners cannot fall through and turn a page.
- Both readers' top panel is the original single row (close, the title
  leading, the actions) with 22-point symbols (`readerTopBarSymbol()`). On a
  compact-width iPhone with a Dynamic Island (`hasDynamicIslandAbove`: a top
  safe area of 55 or more, which only island iPhones have in portrait),
  `ReaderChromeMetrics.topBarScreenTop` places it 6 points above the bottom
  of the safe area, just under the island (56 points on an iPhone 17 Pro,
  whose island measures 14 to 50.7 points; it used to start at 70). Notched
  iPhones, iPad and landscape keep it 8 points below the safe area. Builds
  150 and 151 wrapped the panel around the island; Ram reverted to the
  original shape in build 152.
- Top bar titles use `ReaderTitleLines` (`ReaderTitleLines.swift`), which
  drops a second line that repeats the first. EPUB shows the current
  contents entry (`EPUBSectionSelection.currentTitle`: the entry the
  Sections list checks, else the nearest earlier entry) over the book title,
  or the book over the series before the first entry. Manga shows the
  series over the book.
- Image-reader Live Text is off at every reader open. Attach VisionKit's
  interaction only while it is on, keep its supplementary buttons hidden, and
  let the first tap away from a selection only clear it. Page thumbnails come
  from provider thumbnail routes or on-device bytes, never from new
  full-resolution downloads. Kavita's first thumbnail request for a book must
  run alone.
- The readers' page and section sliders are `ReaderPageSlider`
  (`Tsundoku/Reader/ReaderPageSlider.swift`), not the system `Slider`, so the
  handle can stay 28 × 18 points; while dragged it grows to 44 × 28 and
  becomes clear Liquid Glass in the light appearance (Ram's choice; over
  the black panel it shows the track through it like a lens). A drag must
  start within
  `ReaderPageSliderGeometry.grabRadius` of the handle. A scrub updates a preview
  until release. EPUB keeps the slider on a released section
  (`pendingSectionScrub`) until a section is presented or the load ends, so
  it does not spring back while the section loads. It is cleared where
  loads end (activation, failure, the stall watchdog, reset), not by
  observing `isLoadingSpine`, because a prefetched section can start and
  finish in one update. A cancelled drag or hidden chrome discards the preview, and
  a new drag can start immediately. The slider exposes a
  system slider through `accessibilityRepresentation` (`reader.pageSlider`,
  `epub.sectionSlider`). XCUITest's `adjust(toNormalizedSliderPosition:)`
  cannot drive it; drag with coordinates instead (the handle's centre is 14
  points from the leading edge at the minimum).
- `Tsundoku/UI/Shared/DesignSystem.swift` holds the shared visual tokens
  (radii, hairlines, shadows), `displayHeader()` rounded headers, and the
  `cardSurface`/`floatingSurface` material language. Reader panels stay
  near-black (see `readerChromePanel()`); Liquid Glass was tried there in
  builds 150 and 151 and reverted at Ram's request. Only the slider handle
  uses glass, while dragged.
- iOS 26.5 ignores `NSAccentColorName` at runtime, so the app accent (with its
  dark-mode variant) is applied via `.tint(Color(.accent))` at the app root in
  `TsundokuApp.swift`; do not remove it assuming the asset alone suffices.
- A menu-style `Picker` keeps the tint it was created with (SwiftUI hosts it
  in a UIKit button), so one that can be on screen while the theme changes
  needs `.themedMenuPicker()`; Settings' pickers use it. Segmented pickers,
  toggles and `Color.accentColor` follow the theme tint on their own.
- Image-reader settings edited while a book is open apply live
  (`ReaderCollectionController.updatePreferences`). Mode and spread
  changes start a new controller through `ReaderScreen`'s `.id`; page gap,
  wide pages, border crop and keep-cover-single relayout the open one
  silently around the current position (`ReaderLivePreferencePolicy`), and
  a vertical gap-only change keeps its cells so the slider does not flash.
- Page Turn Controls (`ReaderRemoteControls`) bind keys, controller buttons
  and Apple Pencil gestures to reader actions. No presets; bindings are
  device-local and never synced. A bound key replaces the image reader's
  built-in command for that key (`ReaderBuiltInKeys`), and readers accept
  presses only while nothing covers the page.
- Haptics use `.sensoryFeedback` only for manual mark read/unread outcomes
  (`ManualSyncFeedback` predicate, unit tested), bookmark toggles, scrubbing,
  book boundaries, download completion, and lifting/reordering Home sections. The mark-feedback trigger lives
  only in `RootView` because it stays installed beneath the reader covers;
  duplicating it in the readers would double-fire.
- EPUB within-book section turns keep the outgoing page visible with a delayed
  "Loading section…" pill instead of clearing to the full-screen spinner; the
  spinner remains for book opens and cross-book moves. Late reports and taps
  from the outgoing webview are gated while `isLoadingSpine`.
- Catalog load failures render inline `LoadFailureView` with Retry (no modal
  alerts on load paths); first loads with an empty cache show skeleton
  placeholders, never bare spinners. Cached content still renders during
  refreshes.

## Current implemented feature set

- Multiple Kavita profiles with synchronizable Auth Keys. Old Komga profiles
  remain readable in saved setup for compatibility and are ignored by the app.
- Trusted HTTPS, with narrowly restricted LAN-only HTTP support.
- Home with Continue Reading, recently updated, history, and downloads.
- Routine widget and search snapshots use `SystemSnapshotInput.prepare()`
  off the main actor. Keep the cancellation check before publication so an
  older result cannot replace a newer foreground or background flush.
- App Intents expose library search and indexed series entities to Shortcuts,
  Siri, and Spotlight. Read/Open Series resumes the preferred incomplete book or
  opens the series page when no reading has started.
- Continue Reading widgets show shared cover artwork and exact resume links in
  small, medium, and large sizes. They list Home's Continue Reading rail in
  its order: once Home has resolved its cards' books it calls
  `publishWidgetContinueReading` with them, so each widget item is the
  card's book at its newest page (`WidgetContinueReadingPolicy`), titled
  like the card (`ResumeTitles`) and drawn with the book's cover once
  `PosterCache` has it (the publisher fetches the first eight). The
  widgets make no requests of their own. Reading on the device is laid
  over the stored rail at once. Before
  Home has published a rail the widgets fall back to local reading
  history. An item without a known book has an empty `bookID`, shows "In
  progress" and opens the series page. Reading Statistics widgets show
  pages read today and this week across devices. Settings > Reading
  Statistics (`ReadingStatisticsView`) shows the history by Day (hours),
  Week, Month and Year (months; tapping one opens it) with animated
  Swift Charts bars (the Day/Week/Month/Year picker is a pinned glass
  section header, so it stays below the bar while the page scrolls; a tap shows the bar's total in a callout; in Year a
  second tap opens the month), a calendar heatmap
  and a GitHub-style Activity map (`ReadingActivityLayout`,
  `ReadingActivityCard`) sharing one card: a two-icon toggle at the card's
  top right (`ReadingHeatmapStyleToggle`, stored device-locally as
  `stats.heatmapStyle`, default calendar) swaps them. Activity follows the
  selected period: Day shows hourly
  AM/PM rows, Week shows seven days, and Month/Year use week columns with
  weekday labels, month dividers and tap totals. Year covers the selected
  calendar year. Hour cells show recorded reading; manual day edits remain
  in the daily total with an explanatory caption. Selecting a cell leaves
  the period unchanged, and changing periods clears the callout.
  Activity callouts sit outside the horizontal scrolling content and clamp
  to its visible viewport. Full goal colour is reserved for reaching the
  daily goal. Widget streaks retain their full stored length but expire
  after a missed day even when the app has not published another snapshot.
  Manual statistics/goal saves first flush prior automatic advances before
  calculating an edit, then use an isolated SwiftData context, publish only
  after a successful save, and keep their editor open with an error when
  persistence fails. Automatic reading counters retain pending model
  changes for a later save instead of publishing an unsuccessful write.
  Charts scroll horizontally between periods with sparse date labels and
  an optional previous-period comparison; arrows and scrolling share the
  selected period through a paged `TabView` tagged by period start. Each
  chart renders only that period's marks; using one continuous chart's
  date-axis scroll offset made its data disagree with the heading.
  The hourly timeline normally starts within the last
  62 days and extends when an older day is selected.
  The calendar heatmap
  (`ReadingCalendarLayout`, drawn by `ReadingCalendarHeatmap`: a week row,
  an ordinary month calendar, or twelve small month calendars, 4 per row
  on iPhone and 6 when the card is 560 points wide) remains alongside it.
  The page also shows streaks, the daily goal ring, period totals,
  reading time, pages per hour, top series and
  books, and an editor that sets a day's total or adds/removes pages.
  The page has no explanatory footnote at the bottom (removed in build
  187 at Ram's request).
  Tapping a calendar day only selects it for the card below; it never
  changes the period (Ram found the GitHub-style map of build 178, weeks
  as columns, hard to read, and its taps moved it). The grid is one tap
  target that picks the nearest day, because year squares are about 9
  points on iPhone. Say "stronger colour", not "darker": dark themes
  brighten busy days. It uses the theme's Settings accent. The Reading
  Calendar widget (`ReadingCalendarWidget`, all four system sizes) shows
  this month (large adds this week's bars; extra large shows the year
  beside the week) from `ReadingStatistics.recentDays`, the daily totals
  from the start of last month, this year or the last 53 weeks,
  whichever is earliest. The Activity widget (`ReadingActivityWidget`, all
  four sizes) draws the same recent-weeks map as Home's Activity card
  (`ReadingActivityRecentGrid`, `ReadingActivityLayout.recentWeeks`), as
  many weeks as fit each size and a year in extra large. The Reading Stats
  widget (kind `reading-statistics`, so placed widgets carry over) matches
  Home's Reading Stats card: goal ring, today, streak and the week. The
  calendar files, `ReadingPeriod.swift`, `ReadingActivityLayout.swift` and
  `ReadingActivityGrid.swift` are compiled into the widget extension, so
  they must not use `AppState`. `ThemedWidget` applies the system's content
  margins. On the iPad mini's smaller WidgetKit canvases it caps the margins
  at 11 points and enables compact layouts so headers and rows fit. The widgets
  draw in the app's theme and Light/Dark choice (`ThemedWidget`): the app
  writes `AppAppearanceSettings` to the app group
  (`TsundokuSharedStore.saveAppearance`, from `AppState
  .publishWidgetAppearance` whenever the settings change) and reloads the
  timelines. The palettes and textures live in
  `Tsundoku/UI/Shared/ThemePalette.swift` and the theme types in
  `Tsundoku/Domain/AppAppearance.swift`, both compiled into the widget
  extension, so they must not use `AppState` or the app's asset catalog
  (`Color.tsundokuAccent` spells out the AccentColor asset; keep them in
  step). Lock Screen widgets, the control and the download Live Activity
  keep the system styles.
- Cloud-synced pinned series at the top of Home; Pinned, Continue Reading, and
  Recently Updated use the same poster/title rail presentation.
- Library selection including All Libraries and a per-server default library.
- Series, collections, readlists, search, cached catalog fallback, and manual
  cover refresh. Series content uses deterministic numeric/natural ordering.
- Consistently cropped manga-cover cards.
- Paged LTR, paged RTL, and vertical continuous reader modes.
- Spreads, cover-alone handling, wide-page fit/splitting, border crop, pinch and
  double-tap zoom, brightness, bookmarks, slider, keyboard controls, cross-book
  swipe/scroll navigation, realtime page number, loading progress, and prefetch.
- Kavita catalog/search/covers/collections/reading lists, image/PDF page APIs,
  progress/adjacency, and paged/scrolling EPUB with TOC, typography, bookmarks,
  precise resume, and controlled external links.
- Provider-neutral progress write-back, cross-device resume, durable queue,
  manual read/unread acknowledgement, exit/background flush, and sync-problem UI.
- Background image/PDF page and prepared EPUB spine/resource packages with
  storage controls and resumable task descriptors. Transfers use the system
  background URLSession and request relaunch events. Active
  downloads expose progress through Lock Screen/Dynamic Island Live Activities.
- Verified AniList implicit OAuth and MAL PKCE connection flows with bundled
  public-ID resolution, advanced manual overrides, persisted account/expiry
  state, reconnect handling, and link-preserving disconnect; Manga-only Kavita
  tracking, confidence-gated automatic matching, manual link overrides,
  independently optional chapter/volume mappings,
  mapping review, and queued outbound tracker updates.
- Configure-once setup: CloudKit synchronizes server profiles, enabled-server
  selection and app appearance by default, reader settings when enabled,
  tracker Client IDs, tracker links, pins, history, and reading-statistics
  buckets while iCloud
  Keychain synchronizes server credentials, OAuth tokens, and versioned mirrors
  of setup, appearance, home, tracker-link, and statistics state.
  Foreground reconciliation tolerates either store arriving first, and MAL
  refresh tokens renew expired access tokens. Settings can reset only
  device-local data or explicitly erase synchronized setup everywhere.

## Build, test, and simulator workflow

Host state at handoff (checked 2026-12-15):

- Xcode 27.2 (`27B52`) at `/Applications/Xcode.app` is the only Xcode and the
  active developer directory; the Xcode 26.6 and 27.0 beta installs are gone.
  Simulator runtimes: iOS 26.5 and iOS 27.1. XcodeGen 2.45.3.
- Test simulators (iOS 26.5, connected to the live Kavita server through Add
  Server, and holding no other downloads, so UI tests may clear their
  Downloads): Tsundoku iPhone 17 Pro `C6AC57C4-1681-4A1A-BECF-135B6777A019`
  and Tsundoku iPad mini (A17 Pro) `3A0E6D0B-4F5A-44B0-AC22-2295F2A4237F`.
  iPhone Duo `06684FC9-C971-4158-8C68-19CE63841FF3` runs iOS 27.1. The
  "Shots" devices belong to the App Store screenshot studio; the Westview,
  S2S and WV devices belong to other projects. The iOS 27.0 devices and the
  tracker workstream simulators (whose Keychains held the AniList/MAL test
  sessions) older notes mention no longer exist, so tracker live checks need
  the test accounts signed in again. iPhone 18 needs the iOS 27.2 runtime
  (about 8 GB), which is not installed.
- Each simulator device is a symlink in
  `~/Library/Developer/CoreSimulator/Devices` to a folder under
  `/Volumes/Samsung 2TB/mac/Simulators/Devices`, and the simulator service
  runs them from there. (In July 2026 linking the whole `CoreSimulator`
  folder to the drive failed: macOS denied the service removable-volume
  access.) The simulators therefore need the drive mounted.
- Use external Derived Data under
  `/Volumes/Samsung 2TB/AI/XcodeDerivedData/Tsundoku` because the host volume is
  constrained. `ScreenshotStudio` and `TsundokuShots` beside it hold the App
  Store screenshot builds that `Build/Shots` scripts read; put other one-off
  derived data, test results and logs in a scratch folder and delete them
  afterwards.
- Simulator builds must not pass `CODE_SIGNING_ALLOWED=NO` when the app will be
  launched: without entitlements the CloudKit container is nil and the app
  crashes at startup. Plain test runs are fine with it.
- Prefer exact simulator IDs in destinations; name-based automation has
  selected the wrong runtime before.
- Reader presentation is in-memory. A normal cold launch opens Home, and
  returning to the existing process keeps the reader open. Pending and saved
  reading progress persist independently. Explicit widget and deep-link
  navigation still works on cold launch.
- To screenshot a reader without a UI test, write a JSON
  `SystemNavigationRequest` (`{"id":UUID,"kind":"series","serverID":…,
  "seriesID":…,"bookID":…}`) as data to `tsundoku.system.pending-route.v1`
  in the app group's preferences
  (`simctl spawn <device> defaults write <group container>/Library/Preferences/group.com.kramji12.KomgaReader … -data <hex>`),
  then launch the app: it opens the book like a widget tap. `simctl openurl`
  shows a system "Open in" prompt that `simctl` cannot accept. Terminate the
  app afterwards if the reader was left open. Server IDs appear in
  the app's `cachedLibraries.<server>` preference keys.
- To profile the simulator app, Instruments' `xctrace --attach` hung; macOS
  `sample <pid> <seconds> 1 -file out.txt` works because simulator apps are
  host processes (match `.../Tsundoku.app/Tsundoku -readerPresentation`).
  Main-thread busy time is its samples outside `__CFRunLoopServiceMachPort`.
- Boot one simulator at a time. On 2026-11-29 three booted simulators filled
  the internal disk (15 GB to 119 MB); shutting them down returned 9.6 GB.
- Disk space is often critically low. Check `df -h /` before builds. It is safe
  to remove disposable `DerivedData`, `.archive-derived-data`, and exported IPA
  directories, but preserve user source/data and the latest archive as needed.
- `Build/` is ignored by Git. Keep `Shots/` (App Store screenshot studio and its images), the `Scripts` link
  (temporary UI-test projects generated into `Build/` need it), and archives
  of builds TestFlight can still install (uploaded within 90 days). dSYMs are
  uploaded with each build, so older archives are not needed. Put test
  results and logs in a scratch folder, or delete them after a build.

Regenerate after changing `project.yml` when XcodeGen is available:

```sh
xcodegen generate
```

Run unit tests on the test iPhone (then the iPad mini, `3A0E6D0B-…`):

```sh
xcodebuild test -quiet \
  -project Tsundoku.xcodeproj \
  -scheme Tsundoku \
  -destination 'platform=iOS Simulator,id=C6AC57C4-1681-4A1A-BECF-135B6777A019' \
  -only-testing:TsundokuTests \
  -derivedDataPath "/Volumes/Samsung 2TB/AI/XcodeDerivedData/Tsundoku" \
  -resultBundlePath "$SCRATCH/phone.xcresult" \
  CODE_SIGNING_ALLOWED=NO
```

Quiet XCTest output may omit the summary, so read it from the result bundle:

```sh
xcrun xcresulttool get test-results summary --path "$SCRATCH/phone.xcresult" --compact
```

For on-screen checks, generate a temporary XCUITest project under `Build/`
(ignored): a `check.yml` that includes `../../project.yml` and adds a
`bundle.ui-testing` target and scheme, a `Scripts` link to `../../Scripts`,
and `UITests/*.swift`; then `xcodegen generate --spec check.yml --project .`
and `xcodebuild test -scheme <name>` against an exact device ID (see
`Integration/FEATURES_BUILD_87.md` for the first one). XcodeBuildMCP's
bundled AXe reported taps as successful that never reached the simulator
under Xcode 27.0. `simctl io screenshot` cannot write to the external
drive, so save frames on the local disk. Confirm the device that actually
booted with `xcrun simctl list devices | rg '\(Booted\)'`.

## Signing and TestFlight

Local builds (Ram's Mac) use automatic signing with the Xcode account. CI
builds use manual signing with a separate CI distribution certificate and
the "Tsundoku CI App Store" / "Tsundoku CI Widgets App Store" profiles,
stored as secrets in the GitHub `testflight` environment. Both read and
write App Store Connect through a limited API key: locally from the
gitignored `Config/AppStoreConnect.env` (copy the `.example`; the `.p8`
lives in `~/.appstoreconnect/private_keys`), in CI from the environment.

For a TestFlight release from this Mac:

1. Commit the work on the `ram/` branch. Do not edit the build number.
2. Run the tests and proportionate simulator/live checks.
3. Run `Scripts/testflight-local.sh` (add `--notes "..."` to replace the
   default What to Test text, `--group NAME` to override the group, or
   `--no-upload` for a local verification only). It takes the next build
   number from App Store Connect, archives to `Build/Tsundoku-<BUILD>.xcarchive`,
   exports with `Config/ExportOptions-Local-export.plist`, runs
   `Scripts/verify_export.py` (signature, entitlements, versions, dSYMs,
   raster icons, private files), uploads with
   `Config/ExportOptions-Local-upload.plist`, waits for Apple's processing,
   then sets What to Test and adds the build to the group. Apple's
   processing has two stages: App Store Connect marks the build VALID a
   few minutes after upload, then TestFlight keeps processing it
   (`buildBetaDetail.internalBuildState` PROCESSING, often 10 to 40
   minutes); until that ends, adding it to a group returns HTTP 404. The
   script waits for both, up to 90 minutes; `swift Scripts/asc.swift
   testflight-state --build N` shows the second state.
4. Write `docs/builds/<BUILD>.md` and push the branch.

App icons must be valid raster assets; an earlier SVG icon caused
`ITMS-90013 Corrupt Image File`. Never export with
`testFlightInternalTestingOnly`: such builds can never reach the external
group. Report "uploaded, processing" until the script reports the group
assignment; only then is the build installable.

Contributor builds come from `.github/workflows/testflight.yml` on every
push to `dev/**` (or a manual run, which can pick the group). It follows
the same steps on a GitHub macOS runner and comments the build number on
the branch's open pull request. `.github/workflows/ci.yml` runs the
secret scan, the XcodeGen check and the unit tests on every pull request.

## Known validation gaps and caution areas

- OAuth, automatic matching, conflict gating, and one explicit AniList mutation
  have live coverage. Real-provider readback for workstream 04's independent
  chapter/volume payload combinations and token-expiry behavior remain deferred
  to workstream 06.
- CloudKit entitlements and local configuration are verified, but the production
  schema was not recently audited in CloudKit Console because the web session
  expired. Content-server progress does not depend on CloudKit.
- The live Kavita account now contains EPUB, image/archive Manga, and Comics;
  these paths passed live validation for build 31. PDF request construction and
  extraction remain deterministic-unit-tested until representative PDF content
  is available.
- Physical-device background transfer relaunch, force-quit behavior, and long
  offline sessions still need more testing.
- Siri phrase recognition, widget interaction, and statistics reconciliation
  passed simulator/runtime and deterministic coverage; final cross-device timing
  should still be exercised on the user's physical iPhone and iPad through
  TestFlight because CloudKit and iCloud Keychain delivery are asynchronous.
- Continue profiling 500-page books for memory growth and stale image requests.
- Manual force-quit can terminate iOS background execution; pending progress
  must remain durable and retry next launch.
- Background downloads should use the existing background URLSession path. Do
  not replace it with foreground tasks.
- Keep per-page download work off the main thread and out of SwiftData.
  Every `DownloadRecord` change redraws each screen that queries downloads,
  including hidden tabs, so callbacks go through `recordProgress` (coalesced
  by `DownloadProgressPolicy.flushInterval`) and `refill(_:)`, not a save and
  a full `schedule()` per page. Assign `@Observable` values the tab bar reads
  only when they change.
- Screens stay mounted beneath the reader (Continue Reading pushes Series
  Details under it) and in other tabs. Each settled reader page saves
  history, statistics and progress, and every SwiftData save refreshes each
  mounted `@Query`; every UserDefaults write also invalidates each mounted
  `@AppStorage`, whatever its key. A redraw must therefore stay cheap: no
  per-row sorting or scans in lists (build 197 found Series Details sorting
  the whole series once per row, which froze reader flings for 100–250 ms
  in the simulator). Prefer `@State` read once from defaults on
  heavy screens. A fling probe driving `ReaderCollectionController`'s drag
  and deceleration callbacks inside the real app, plus `sample`, exposed it;
  a `ReaderHost`-only harness does not.
- Avoid broad navigation rewrites: the custom bar behavior reflects many rounds
  of user feedback and has regression tests.

## Before handing off another change

- Keep changes scoped and preserve cached/offline behavior.
- Add or update tests for pure policies, page math, and state transitions.
- Verify both iPhone and iPad layouts when navigation or reader chrome changes.
- Verify active-provider write-back rather than assuming a local row update
  means success.
- Do not claim a TestFlight build is available until upload succeeds; distinguish
  “processing” from “ready to install.”
- Update this file when architecture, build numbers, validation status, or major
  UX invariants change.
