# Version 1.1 features — build 87

Branch: `claude/1.1-features`, based on `main` at `e032cc5` (version 1.0,
build 86, waiting for App Review). Marketing version: 1.1. Build: 87.

## Changes

- **Page thumbnails (image reader).** A grid button in the bottom reader bar
  opens a full-screen, opaque near-black page overview. The current page is
  outlined, bookmarked pages carry a bookmark badge, and tapping a page jumps
  there. Like a slider jump, a grid jump resets statistics counting to the
  destination. While the slider is dragged, a floating preview shows the
  target page thumbnail and number.
  - `PageLoader.thumbnail(for:zeroBasedPage:client:)` downsamples bytes already
    on the device (reading cache, page cache, or matching downloaded package)
    without promoting them into the reading cache. Otherwise it uses the
    provider thumbnail route: Komga `api/v1/books/{id}/pages/{n}/thumbnail`
    (one-based, 300 px) or Kavita `api/Reader/thumbnail?chapterId&pageNum`
    (zero-based, about 320 px). Thumbnails are cached in memory (400 images /
    48 MB) and on disk under `Caches/PageThumbnails`, which Reset This Device
    removes along with `PageCache`.
  - Kavita renders a chapter's complete thumbnail set on its first request
    (about 4 s for a 209-page volume, then about 0.2 s per page). The first
    request for each book runs alone before the grid fans out
    (`ServerCapabilities.pageThumbnailsNeedWarmup`).
- **Live Text (image reader).** Off by default for every reader session. It is
  turned on by the `text.viewfinder` button in the bottom bar or by pressing
  and holding a page. A long press also reveals chrome so the lit button shows
  how to leave the mode. VisionKit's `ImageAnalysisInteraction` is attached only
  while the mode is on, and its own supplementary buttons are hidden.
  Recognized text is highlighted and supports the system menu: Copy, Select
  All, Look Up, Translate, and Share. While it is on, touches over text (or any
  touch while a selection exists) belong to the text interaction. The first tap
  away from a selection only clears it, and the next tap turns pages or toggles
  chrome as usual.
- **Want to Read (Kavita only).** A star in the series toolbar adds or removes
  the series using Kavita's `api/want-to-read` routes. Home shows a Want to Read
  rail after Continue Reading. It renders from the cached ID list while
  refreshing and keeps the cached rail if a refresh fails. Its context menu
  offers Remove from Want to Read. Komga profiles show neither control.
- **Multi-select on series pages.** Series actions > Select books, or a book's
  Select action, enters selection mode. The navigation bar shows the selection
  count, Select all/Deselect all, and Done. A floating action bar offers Mark
  read, Mark unread, and Download.
  - Bulk read state is one provider operation with one toast ("Marked read in
    Kavita · N books"). Kavita batches chapters per series through
    `mark-multiple-read`/`mark-multiple-unread`; Komga sends books in order.
  - After success, local resume artifacts are cleared per book. The series
    reloads even after a failure, because Komga may have applied some books
    first. That reload also re-synchronizes linked trackers from the provider's
    complete state instead of publishing per-book tracker updates.
- **Mark previous as read.** A book's action menu offers it whenever an earlier
  book in reading order (not display order) is incomplete.
- **Lock Screen widget.** `ContinueReadingAccessoryWidget` supports
  rectangular (series, book, page, progress gauge), circular (progress gauge),
  and inline families, and opens the exact resume link.
- **Control Center control.** `ContinueReadingControl` runs
  `ContinueReadingIntent` (in both the app and widget targets). The intent opens
  Tsundoku and routes to the most recent valid shared-snapshot resume item
  through the existing pending-route mechanism. With nothing to resume it only
  opens the app.
- **Slider fix (existing behavior).** On iOS 26, SwiftUI `Slider` reports
  editing ended and then immediately editing began, with no final end, when a
  drag is released. `isScrubbing` stayed true, so scrub haptics fired on
  ordinary page changes afterwards. An editing-began report within 0.15 s of a
  release is now ignored (`ReaderScrubPolicy`), and the preview and haptic
  follow only drag-driven slider values.

## Validation

- Complete suite: 240 passed, 0 failed, 1 credential-gated skip (Xcode 27.0
  27A266a, iOS 26.5 Tsundoku iPhone 17 Pro `01462DD3-…`). New coverage:
  Kavita Want to Read list/membership/update requests, per-series bulk
  batching, the bulk toast with retained completed checkpoints, Kavita and Komga
  thumbnail routes, local thumbnail downsampling, previous-unread ordering,
  selection copy, cache policies, Live Text touch ownership, the spurious slider
  editing policy, and Control Center routing.
- Live Kavita checks on the iPhone simulator were driven by a temporary
  XCUITest harness (`Build/ui-validation.yml`, not committed). The bundled AXe
  1.8.0 reports successful taps under Xcode 27, but they do not reach the
  simulator, and this Xcode no longer ships a separate Simulator.app.
  - Want to Read: added One Piece - Digital Colored Comics (server confirmed),
    saw the Home rail, removed it from the rail's context menu, and the server
    list is empty again, as before testing.
  - Selection: selected Volumes 3–4 of that series and ran a bulk Mark unread,
    which was idempotent because they had no progress. The toast read "Marked
    unread in Kavita, 2 books". Row menus showed Mark previous as read and
    Select, and Select all selected 99 books. Mark read was not run live,
    because Kavita records reading sessions that cannot be undone. Its request
    shape has unit coverage.
  - Reader: the grid rendered Kavita thumbnails, and jumps to pages 10 and 2
    worked. The scrub preview appeared during a drag and disappeared on
    release. Live Text highlighted text on a text page and on a colour manga
    page, and a speech-bubble selection showed Copy, Select All, Look Up, and
    more. Long press enabled the mode and revealed chrome.
  - Volume 2's Kavita checkpoint was moved during these checks and returned to
    its original raw page 1 (displayed Page 2) each time. Only its modification
    timestamp changed.
- Lock Screen and Control Center placement was not exercised in the
  simulator. Both extensions compile, and the control's routing has unit
  coverage. Check both on a device from TestFlight.
- iPad reader layout was not checked live; the iPad simulator still has no
  server setup. The grid uses adaptive columns with larger iPad cells.

## Distribution

The signed archive (`Build/Tsundoku-87.xcarchive`, version 1.1 (87) for the
app and widget) was exported with the checked-in `Build/ExportOptions.plist`,
without `testFlightInternalTestingOnly`. App Store Connect reported "Upload
succeeded" at 01:39 EDT on 2026-09-28 and began processing the package
(`Build/export-87-upload.log`). Because 1.1 is a new version train, external
TestFlight groups need Beta App Review for this build; internal testers can
install it once processing finishes. Version 1.0 (build 86) remains the App
Review submission.
