# Build 133: reader, downloads, and selection refinements

Branch `claude/reader-downloads-refresh`, cut from Forgejo `main` at `c558476`.
The first commit records the build 132 changes that were uploaded to TestFlight
from an uncommitted working tree (alphabet letter bubble, glass selection panel).

## Behaviour

### Reader

- **Section/chapter boundary arrow (vertical modes).** Pulling past the start or
  end of an EPUB section in Vertical scroll, or past a manga chapter/volume edge
  in Vertical continuous, draws a line in the revealed rubber-band gap. It bends
  into a chevron as the pull grows and is fully formed (with a light haptic) at
  the existing 36-point threshold. It points the way the reader is pulling (up at
  the end, down at the start). EPUB uses the page theme's ink so it stays visible
  on Light and Sepia; manga uses white on the black gutter. Pull values live in a
  small `@Observable` model so per-frame updates redraw only the indicator.
  Paged modes are unchanged. `ReaderBoundaryPullIndicator.swift`.
- **Single Save button.** Both in-reader settings forms drop the greyed-out
  "Save for This Series"/"Save Globally" rows. The toolbar now has Discard/Close
  on the leading side and one Liquid Glass prominent **Save** on the trailing
  side, enabled once the preview differs. Save asks "Apply these settings to…"
  with **This Series** and **Globally**; the dialog explains both. The separate
  build 129 global confirmation is folded into this one prompt. Cancel keeps the
  preview open. Scope semantics (`ReaderPreferenceScope`) are unchanged.
- **EPUB internal links.** Kavita rewrites book-internal anchors to
  `href="javascript:void(0)"` with `kavita-page`/`kavita-part` attributes, and
  the sanitizer turned those into `href="#"`. With content JavaScript disabled,
  nothing followed them, and WebKit's `#` navigation could jump to the top of the
  section. The reader's tap handler now hit-tests the tapped point; a link
  navigates instead of toggling chrome or turning the page (links win over the
  paged edge zones). `kavita-page` goes to that section and `kavita-part`; a bare
  `#id` goes to that element in the current section; a relative link Kavita could
  not map (normally a publisher contents page outside the spine) opens Sections.
  Every `linkActivated` WebKit navigation is now cancelled; http(s) still open in
  the system browser. Locator restoration accepts element ids as well as XPath,
  so table-of-contents and link fragments land on their element.
- **Chapter header → table of contents.** Chapter headings that link to the
  book's contents page now go there (or to Sections when that page is outside the
  reading order). Tapping the title in the EPUB reader's top bar also opens
  Sections.
- **Minimal chrome.** Not implemented; a mockup was produced for review.

### Downloads

- The Downloads tab mirrors the Library: an "On This Device" header with stored
  size, then a cover grid of downloaded series (`SeriesGridMetrics`, the same
  2:3 cards) captioned with book count and size. A card opens a downloaded-series
  page listing its books.
- Unfinished downloads (downloading, queued, paused, failed) sit in a collapsible
  "Downloading · N" section at the top with the existing progress rows, total
  speed, and a pause/resume button per row. The section disappears once nothing is
  unfinished.
- **Select** enters multi-select: tap cards (whole series) and unfinished rows,
  Select All/Deselect All, and Delete from a Liquid Glass bar, behind a
  confirmation stating the count and size. The downloaded-series page uses native
  List edit-mode selection for individual books.
- Series pages show download progress directly beneath each book that is
  queued/downloading/paused/failed (bar plus "Downloading · 34 of 120").

### Selection and navigation

- Range drags from a selection circle now auto-scroll the list when the finger
  rests within 72 points of the visible top or bottom (speed ramps up to 1,100
  pt/s). The drag recognizer moved from each circle onto the list's scroll view, so
  it survives the starting row being recycled while scrolling.
- Settings → Appearance → **Keep Tab Bar Expanded** (iPhone only, device-local
  `@AppStorage`) switches `tabBarMinimizeBehavior` from `.onScrollDown` to
  `.never`. iPad stays fixed as before.

## Known issue noticed, not changed

- The EPUB bottom-bar layout picker (Paged/Vertical scroll) only takes effect at
  the next section load when the settings preview is closed, because
  `reloadSettingsPreview` returns early without a preview. It is not persisted.

## Validation

- Unit tests: 486 of 488 passed, zero failures, two credential-gated skips
  (iOS 26.5 Tsundoku iPad mini). New coverage: link resolution policy and a
  rendered-WebKit link hit test, element-id and paged locator restoration,
  pull measurement and arrow geometry, safe-area arrow placement, Downloads
  selection/pruning/copy, inline progress labels, auto-scroll speed, the
  tab-bar minimize policy, and the save-scope prompt.
- Live UI (temporary XCUITest harness `Build/reader-downloads-133-ui.yml`, not
  committed) on new iOS 26.5 simulators, Tsundoku iPhone 17 Pro and Tsundoku
  iPad mini (A17 Pro), connected to the live Kavita server. iPhone 18 needs
  the iOS 27.2 runtime, which is not installed. All checks passed on both
  devices except Keep Tab Bar Expanded, which is iPhone only:
  - Manga and EPUB: Save is disabled until an edit, then asks This Series or
    Globally; Cancel keeps the preview; Discard closes it.
  - EPUB title opens Sections; on the book's Contents page, the "Chapter 5"
    link went from Section 6 to Section 13 without hiding the chrome.
  - Vertical scroll: a half pull showed the partly bent arrow below the
    Dynamic Island; a full pull moved back to Section 12.
  - A range drag held near the bottom selected 49 books in one gesture
    (earlier Duo run); the same check passed on both new devices.
  - Starting a download showed "Downloading · N of M" under the book; the
    Downloads page showed the active section, which disappeared after bulk
    deletion. A completed download (One Piece Volume 35) appeared as a grid
    card, opened its downloaded-series page, and was deleted with List
    selection.
- Kavita state: Dune Messiah's checkpoint moved during the link and pull
  checks and was restored to page 11 with its original locator (only the
  modification timestamp changed). One Piece Volume 16 was unchanged. Test
  downloads were removed, including from the iPhone Duo, which is back to no
  downloads.
- Server-side note: downloading the Dune Messiah EPUB failed at 37 of 42
  files with "Download failed (403): forbidden" from Kavita. Download code is
  unchanged in this build; the inline progress showed the failure correctly.
- Distribution: Release archive 1.3 (133); app and widget versions match. A
  separate local export verified IPA integrity, Apple Distribution signatures
  on app and widget, production push and CloudKit, TestFlight entitlement,
  disabled get-task-allow, the App Group, and no private files. App Store
  Connect reported "Upload succeeded" at 00:00:55 EST on 2026-11-30 and began
  processing. Tester availability is unverified.

## Build 134 follow-up

Feedback from testing build 133, all on the same branch.

- **Dynamic Island:** EPUB text started under the island at the top of a
  section, and in vertical mode scrolling up to reveal it moved to the
  previous section. Pages now pad their top and bottom by the safe area in
  both layouts. The values load with the document and update on rotation.
- **Cancelling a section move:** pulling past the threshold and then easing
  back still moved on, because the request was remembered until release. A
  move now requires the pull to be past the threshold when the finger lifts.
  The build 72 quick-release fallback (stale offset samples) also requires the
  finger to still be moving outward. Vertical manga used to change chapters
  the moment the threshold was crossed; it now waits for release the same way.
- **Arrow:** stroke 2.5 pt (was 3.5), 46 pt long when flat (was 36). Each half
  keeps its length as it tilts, to at most 22° (was about 38°). Opacity starts
  at 0.55 and is full by a third of the pull; appear/disappear fades are 0.1 s.
- **"1" badges:** the cover badge counts unread books, but Kavita's series
  lists carry no book counts, so every Kavita series was recorded as one book
  and every unread cover showed "1". The badge now needs a real multi-book
  count.
- **Angels' Blood:** its body text is `<div class="tx">` with
  `font-size:small; text-align:justify; text-indent:1em`. The reader's size,
  line-height, alignment and indent rules only targeted `p`, `li` and
  `blockquote`, so none applied. `EPUBTypographyNormalizer` finds the most-used
  block class (and same-size variants such as `tx1`) and applies the reader's
  paragraph rules to it. Other fixed sizes become rem relative to that body
  size, so headings scale proportionally.

### Validation

- Unit tests: 492 of 494 passed, zero failures, two gated skips (iOS 26.5
  Tsundoku iPhone 17 Pro). New coverage: normalizer detection and rescaling,
  rendered WebKit typography and safe-area padding for class-styled text,
  inset injection, pull cancellation, velocity-gated fallback, arrow
  geometry/opacity, and the badge rule. Two offscreen WebKit tests flaked once
  in an earlier full run and passed alone twice; the id-locator test now waits
  for a settled viewport.
- Live UI on Tsundoku iPhone 17 Pro and Tsundoku iPad mini (iOS 26.5), all
  passed: Archangel's Kiss (same Guild Hunter formatting as Angels' Blood)
  section starts cleared the island in paged and vertical modes; its text grew
  with the size slider in Live Preview; a short pull did not move; a full pull
  moved back a section. Sword Art Online - Fairy Dance in Vertical continuous
  moved from chapter 1's last page to chapter 2 on release. The Library showed
  no placeholder badges.
- Kavita state: tests used unread books, because Dune Messiah and Angels'
  Blood were being read during testing. Archangel's Kiss and Fairy Dance
  chapter 1 were reset to page 0 afterwards; chapter 2 was never written.
  Guild Hunter's continue point stayed on Angels' Blood.
- Distribution: Release archive 1.3 (134) with matching app and widget
  versions; a local export verified IPA integrity, Apple Distribution
  signatures, production push and CloudKit, TestFlight entitlement, disabled
  get-task-allow, and no private files. App Store Connect reported "Upload
  succeeded" at 00:48:04 EST on 2026-11-30 and began processing.

## Build 135 follow-up

- **Library selector banner:** the A–Z index (build 131) reserved its column
  with `.contentMargins(.trailing, 30, for: .scrollContent)`, which narrowed
  everything in the scroll view, so the library selector's banner stopped
  30 points short of the trailing edge. The margin now applies only to the
  catalog below the selector, so the banner and its chip row reach the edge.
  The index starts below the selector's measured height, so its letters never
  sit on the banner (on the iPhone 17 Pro the "#" otherwise touched it).

### Validation

- Unit tests: 492 of 494 passed, zero failures, two gated skips (iOS 26.5
  Tsundoku iPad mini).
- Live UI (temporary `Build135UITests` in the ignored harness) on Tsundoku
  iPhone 17 Pro and Tsundoku iPad mini, portrait and landscape on iPad: the
  refresh button sits at the standard 16-point trailing inset in Series and
  Collections, the index starts below the All Libraries chip row, and the
  first cover ends before the index column. No reading state was touched.
- Distribution: Release archive 1.3 (135) with matching app and widget
  versions; a local export verified IPA integrity, Apple Distribution
  signatures, production push and CloudKit, TestFlight entitlement, disabled
  get-task-allow, the App Group, and no private files. App Store Connect
  reported "Upload succeeded" at 09:42:34 EST on 2026-11-30 and began
  processing.

## Build 136 follow-up

- **Downloads row on Home.** Completed downloads appear as a Home row after
  Continue Reading, newest download first (`DownloadedSeriesGroup.recentFirst`),
  using the Downloads tab's card. A card opens the same downloaded-series page,
  which reads from the device. The row lists every server's downloads, like the
  Downloads tab, and hides when nothing is downloaded.
- **Downloaded mark on Continue Reading.** A card shows a circular download
  badge (same fill and ink as the unread capsule) in the top trailing corner,
  directly below the unread count when there is one. It appears when the book
  the card's play button would resume is downloaded; when no resume book is
  known, any downloaded book in the series counts (`HomeDownloadIndex`). Only
  Continue Reading shows the mark.
- **Offline Continue Reading.** Reading history is already recorded for
  downloaded books, but the rail could only show series present in the catalog
  cache or fetched live. Downloaded series now stand in when the cache lacks
  them (cached values still win), with no unread badge because book counts are
  unknown offline.
- **Header spacing.** Home section headers sit 16 points above their rows,
  down from the 28-point section spacing they previously shared.
- **Downloaded cover overflow (existing bug).** `DownloadedSeriesCover`
  clipped before its frame was applied, so filled covers wider than 2:3
  (Angels' Blood) spilled past the card. It now sizes, then clips.

### Validation

- Unit tests: 494 of 496 passed, zero failures, two gated skips (iOS 26.5
  Tsundoku iPad mini). New coverage: resume-book and series-level download
  marks, cross-server isolation, newest-first ordering, and stand-ins without
  unread badges.
- Live UI (temporary `Build136UITests`) on Tsundoku iPhone 17 Pro and iPad
  mini: Home had no Downloads row and no mark; downloading Archangel's Kiss
  (Guild Hunter, 2.9 MB) added the mark under Guild Hunter's "12" and the
  Downloads row, whose card opened the downloaded-series page; removing the
  download hid both. The simulators have no local reading history, so the
  series-level rule was exercised live and the resume-book rule by unit tests.
  The offline stand-in path is unit-tested only.
- Kavita state: downloading changes no progress. Both simulators had a saved
  reader session left by the build 134 harness (Fairy Dance Chapter 2). It was
  deleted without closing the reader; Kavita still shows Chapter 2 never read
  and Chapter 1 at page 0.
- Distribution: Release archive 1.3 (136) with matching app and widget
  versions; a local export verified IPA integrity, Apple Distribution
  signatures, production push and CloudKit, TestFlight entitlement, disabled
  get-task-allow, the App Group, and no private files. App Store Connect
  reported "Upload succeeded" at 10:16:56 EST on 2026-11-30 and began
  processing.

## Build 137 follow-up

Requests: the app stutters while downloads run; Library covers sit a little
too far from the alphabet index.

- **Download stutter.** Every finished page saved its `DownloadRecord` on
  the main actor, ran a full `scheduleQueue()` pass and refreshed the tab
  badge (whose assignment notified even when unchanged). Each save made the
  series page, Home and Downloads redraw, including the hidden tabs; SwiftUI
  graph updates took 53% of main-thread samples on an idle series page.
  - Background callbacks collect progress in `pendingProgress` and write it
    once per `DownloadProgressPolicy.flushInterval` (0.5 s). An image book's
    package boundary (second-to-last page), an EPUB's completion and direct
    `handle(_:)` callers write immediately. Disk reconciliation paths drop
    pending progress for that book, because the files already include it.
  - A finished page calls `refill(_:)` for its own book; only state changes
    (completion, failure, enqueue, pause, removal) run the full pass.
  - `refreshCount()` reads unfinished records only and assigns
    `activeCount` only when it changes.
  - `BackgroundDownloadCoordinator` creates tasks on a private serial queue
    (creation blocked about 1 ms per page on URLSession's own queue);
    `tasks()`, suspend, resume and cancel drain that queue first.
  - EPUB sections are sanitized in a detached task; writing the section and
    updating the manifest stay on the main actor after re-checking the
    package revision. `handleBackgroundEvent` waits for these.
  - `DownloadPaths.root` prepares its folder once per process (it created
    the folder and set a backup attribute on every page path, also used by
    the reader); `storedPageCount(for:pageCount:)` resolves the book folder
    once.
  - `DownloadedBookCache` decodes each download's book once per payload for
    Home and Downloads grouping; the total speed readout is its own view.
- **Library index gap.** The catalog reserved the index's full 30-point
  column plus its 16-point padding. `LibraryAlphabetIndex.reservedWidth` is
  now 22, leaving 8 points between the covers and the column.

### Validation

- Unit tests: 497 of 499 passed, zero failures, two gated skips (iOS 26.5
  Tsundoku iPhone 17 Pro). New coverage: two concurrent background pages
  share one save and stay unwritten until the interval, the boundary page
  writes at once and the last page completes the book with the badge at
  zero; batched page counting; the decode cache following a changed payload.
- Main-thread profile (temporary `Build137UITests`, Release builds, Tsundoku
  iPhone 17 Pro, macOS `sample` at 1 ms; Instruments could not attach to the
  simulator app). Seven unread We Never Learn volumes (1,361 pages) were
  bulk-downloaded from live Kavita; stored page files were counted at each
  phase boundary.

  | Phase | Before | After |
  |---|---|---|
  | Series page, idle | 69% busy, 21 pages/s | 11% busy, 44 pages/s |
  | Series page, scrolling | 76% busy, 16 pages/s | 16-23% busy, 13-25 pages/s |
  | Downloads tab, idle | 68% busy, 18 pages/s | 11% busy, 39 pages/s |
  | Downloads tab, scrolling | 74% busy, 17 pages/s | 20% busy, 18 pages/s |

  Throughput is network-dependent; the after runs moved pages faster because
  transfers are refilled without waiting on the main thread.
- Live UI on Tsundoku iPhone 17 Pro and iPad mini: `Build136UITests` (EPUB
  download, Home Downloads row and badge, removal), `Build135UITests`
  (Library banner) and the new Library gap test (covers 4–12 points from the
  index) passed on both; both download profiling tests also passed on the
  iPad mini, where all seven volumes completed. Every test removed its
  downloads. Downloading changes no reading progress.
- Distribution: Release archive 1.3 (137) with matching app and widget
  versions; a local export verified IPA integrity, Apple Distribution
  signatures, production push and CloudKit, TestFlight entitlement, disabled
  get-task-allow, the App Group, and no private files. App Store Connect
  reported "Upload succeeded" at 13:04:55 EST on 2026-11-30 and began
  processing.

## Build 138 follow-up

Requests: give Downloads an alphabetical index, and bring Library covers a
little closer to the index, with the same spacing on both.

- **Downloads index.** `LibraryAlphabetIndex` is now shared (with its own
  accessibility name and identifier, `downloads.alphabetIndex`). Downloads
  overlays it below the On This Device bar, which still spans the full
  width; the queue and grid below reserve the column. Letters jump with
  `ScrollViewReader` to `DownloadedSeriesGroup.alphabetTargets`, falling
  back to the nearest letter, and the index hides with no downloads.
- **Downloads order.** Groups sort by `SeriesCatalogOrdering.effectiveTitle`
  (leading "The", "A" or "An" ignored), matching the Library and the letters.
- **Spacing.** `LibraryAlphabetIndex.reservedWidth` is 18 (was 22), so
  covers sit 4 points from the 30-point index column on both pages.

### Validation

- Unit tests: 498 of 500 passed, zero failures, two gated skips (iOS 26.5
  Tsundoku iPad mini). An earlier iPhone 17 Pro run failed only
  `testPagedLocatorOpensTheColumnPageContainingTheTarget`, the documented
  offscreen WebKit timing test, which then passed alone. New coverage:
  article-insensitive download order and letter targets.
- Live UI (temporary `Build137UITests`) on Tsundoku iPhone 17 Pro and iPad
  mini: Downloads showed no index when empty; after downloading Archangel's
  Kiss (Guild Hunter) and Sword Art Online Progressive 6 it showed the index
  below the header, cards clear of it (2–7 points on iPhone), the header at
  full width, and a tap on S selected S; removing the downloads hid it. The
  Library gap test (2–7 points), `Build135UITests` and `Build136UITests`
  passed on the iPad mini, and the first two on the iPhone. Downloading
  changes no reading progress.
- Distribution: Release archive 1.3 (138) with matching app and widget
  versions; a local export verified IPA integrity, Apple Distribution
  signatures, production push and CloudKit, TestFlight entitlement, disabled
  get-task-allow, the App Group, and no private files. App Store Connect
  reported "Upload succeeded" at 13:59:49 EST on 2026-11-30 and began
  processing.

## Temporary UI harness removed

After build 138, at Ram's request, the uncommitted XCUITest harness used for
builds 133–138 was deleted: `Build/reader-downloads-133-ui.yml`,
`Build/ReaderDownloads133UITests/` (including `Build134UITests` through
`Build137UITests`), the generated `Build/TsundokuReaderDownloads133UI.xcodeproj`,
and its Derived Data. The validation results above remain as recorded.

## Build 139 follow-up

Request: give Downloads the Library's library selector so downloads can be
filtered by library, defaulting to All Libraries with a Settings default
like the Library's.

- **Selector.** The Library's chip row is now `LibraryChipRow`, shared by
  both screens. Downloads shows it under On This Device for the active
  server's libraries (cached, refreshed when connected). It scrolls the
  selected chip into view, which also helps a Library default that sat off
  screen.
- **Filtering.** `DownloadLibraryFilter` keeps downloads from the selected
  library on the active server; All Libraries shows every download from
  every server, as before. The queue, grid, alphabet index and Select All
  follow the filter; switching libraries prunes the selection; an empty
  library shows "No downloads in <library>". Storage stays the device total.
- **Library identity.** Kavita books already carry a library ID. Komga's
  `KomgaBookDTO` now decodes `libraryId` into `remoteContext`; downloads
  stored without one use the `CachedSeriesRecord` library of their series,
  and appear only under All Libraries when neither exists.
- **Default.** Settings → Library has "Downloads library" beside "Default
  library", stored per server (`defaultDownloadsLibrary.<server>`), cleared
  with the server, and reset to All Libraries when the library disappears.

### Validation

- Unit tests: 500 of 502 passed, zero failures, two gated skips (iOS 26.5
  Tsundoku iPad mini). An earlier iPhone 17 Pro run failed only
  `testLandscapeEPUBSpreadsHaveTwoColumnsAndWholeSpreadTurns`, an offscreen
  WebKit timing test, which then passed alone. New coverage: library
  filtering across servers with the cached-series fallback, and Komga
  library decoding with and without `libraryId`.
- Live UI (temporary harness, deleted afterwards) on Tsundoku iPhone 17 Pro
  and iPad mini: downloaded Archangel's Kiss (Books), Sword Art Online
  Progressive 6 (Light Novels) and Fairy Dance Chapter 3 (Manga). All
  Libraries showed all three; Manga, Books and Light Novels each showed only
  theirs; DC Comics showed the empty state without an index. Setting the
  Downloads default to Light Novels and relaunching opened Downloads on it,
  with the chip in view, while the Library stayed on All Libraries. The
  default was restored to All Libraries and the downloads removed.
  Downloading changes no reading progress.
- Distribution: Release archive 1.3 (139) with matching app and widget
  versions; a local export verified IPA integrity, Apple Distribution
  signatures, production push and CloudKit, TestFlight entitlement, disabled
  get-task-allow, the App Group, and no private files. App Store Connect
  reported "Upload succeeded" at 14:41:52 EST on 2026-11-30 and began
  processing.
