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
- Settings has three per-device iCloud sync switches. Reader Settings starts
  off and covers Manga & Comics and EPUB defaults, per-series overrides,
  and EPUB presets. The reader uses iCloud key-value storage and keeps the
  existing CloudKit records for compatibility. Appearance and Enabled
  Servers start on. Reading statistics combine daily totals from all devices.
- A normal cold launch opens Home. Returning to the running app keeps the
  reader open. Reading progress persists independently of the presentation.
- Reader page content stays neutral; reader chrome must remain dark and legible
  regardless of the page artwork.
- Reader taps: only the far left/right edges turn pages in paged modes. A center
  tap toggles chrome. Top/bottom taps in vertical mode must never move position.
- In-reader content-server checkpoint writes are silent. Show a sync toast only
  for the final checkpoint after leaving the reader.
- Manual Mark Read/Mark Unread actions always show completion or error toasts.
- Library/catalog data should remain visible from cache during refreshes.
- Covers use a consistent manga-cover aspect ratio and crop to fill.
- iPad uses the same native tab-bar design as iPhone, fixed at the bottom and
  never adapted into the system's top tab bar or leading sidebar. Search remains
  a separate tab.
- On iPad, Library's Series, Collections, and Readlists use the same segmented
  control as iPhone, centered in the Library navigation bar at the top.
- Library's selector banner spans the full width. Only the catalog below it
  reserves the A–Z index column, and the index starts below the banner. The
  catalog reserves 18 points (`LibraryAlphabetIndex.reservedWidth`), so
  covers sit 4 points from the 30-point index column. Downloads uses the
  same index and spacing below its On This Device bar, and sorts downloaded
  series like the Library (ignoring a leading "The", "A" or "An").
- Library and Downloads share `LibraryServerSelector`. With several
  servers it pages horizontally: an All Libraries page, then one page per
  server (All on <server> and its libraries). The header names the visible
  page ("All Servers" on the first) and its menu jumps to a page. Bubbles
  are packed into as few centered rows as fit (`StaggeredChipLayout`),
  filling earlier rows first: bubbles may move out of alphabetical order
  to fill a row, but the All bubble leads the first row and each row keeps
  its bubbles in order. They stagger rather than line up in columns (Ram
  preferred fewer rows to strict order); the selector keeps the tallest page's
  height so the catalog does not move while swiping. A bubble is never
  truncated and always reserves its selected width (checkmark and bold),
  so selecting one does not rewrap the rows. A single server shows one
  such grid. A chip filters to all enabled servers,
  one server, or one library on its owning server. Both screens use the
  Settings default server, with separate "Default library" and "Downloads
  library" settings. A download's library is its book's
  `remoteContext.libraryID`, or its series' cached library for older
  downloads stored without one.
- Home: section headers sit `HomeLayout.headerSpacing` (16) above their rows;
  sections are 28 apart. Downloads is a Home row. Continue Reading marks
  downloaded content with a badge below the unread count (`HomeDownloadIndex`).
- Test primarily on the newest iPhone simulator (iPhone 18 once its iOS 27.2
  runtime is installed; iPhone 17 Pro until then) and an iPad mini. The iPhone
  Duo serves only a small share of users, so it is a secondary check, never the
  main device.

## Current snapshot

- On 2026-12-08, version 1.4/build 163 uses iCloud key-value storage to
  deliver reader defaults, per-series settings, and EPUB presets when
  Reader Settings sync is enabled. It keeps the existing CloudKit records
  and uses saved choices ahead of a Manga mode inferred from opening a
  book. Opening Manga Reader Settings rechecks the saved preferences.
  A regression with separate stores confirmed delayed delivery changes an
  inferred right-to-left mode to the phone's saved vertical scroll mode.
  The 35 focused tests passed. The final iPhone 17 Pro full run passed
  540 tests and skipped two gated tests. The remaining EPUB landscape
  spread timing failure passed in isolation. The app launched on the
  iPhone simulator with signing enabled. The signed app and widget
  export passed build, entitlements, dSYM, and IPA checks, including the
  new key-value entitlement. Xcode's App Store Connect app-record lookup
  returned HTTP 500 on build 163 and on the previously uploaded build
  162. Apple Transporter delivered the signed build 163 IPA at
  10:12 a.m. EST and reported that the app was processing. TestFlight
  availability is unverified.

- On 2026-12-08, version 1.4/build 162 adds a synchronizable iCloud
  Keychain copy of the selected theme and Light/Dark mode. Devices with
  Appearance sync enabled reconcile the copy at launch, in the foreground,
  and after edits. A fresh install waits for a saved appearance before
  publishing. Separate SwiftData stores in the regression test verified
  restore through the mirror and device-local behavior with sync off.
  The iPhone 17 Pro suite passed 539 tests and skipped two gated tests.
  One EPUB folding test failed in the full run and passed in the 18-test
  focused rerun. The signed app and widget export passed build number,
  entitlements, dSYM, and IPA integrity checks. Xcode reported App upload
  complete for TestFlight. Tester availability and live two-device iCloud
  delivery are unverified.

- On 2026-12-07, version 1.4/build 161 adds per-device iCloud sync options
  for Reader Settings, Appearance, and Enabled Servers. Reader sync starts
  off and covers Manga & Comics and EPUB defaults, series overrides, and
  EPUB presets. It keeps edits on the device while off and migrates existing
  reader settings on upgrade. The server checklist and app appearance sync
  by default. Reading statistics still merge daily buckets across devices,
  and a fresh device waits for actual data before publishing a Keychain
  snapshot. The iPhone 17 Pro suite passed 538 tests, skipped two gated
  tests, and hit the known EPUB landscape spread timing failure, which
  passed in isolation. The signed app and widget were exported and both
  build numbers, entitlements, and dSYM UUIDs were checked. Xcode reported
  the upload complete. Tester availability and live two-device iCloud
  delivery are unverified.

- On 2026-12-04, version 1.4/build 160 (same branch) draws the
  Continue Reading and Reading Statistics Home Screen widgets in the app's
  theme and Light/Dark choice, and packs the library selector's bubbles
  into as few rows as fit (filling earlier rows first, out of strict
  alphabetical order). The iPhone 17 Pro full suite passed 538 tests
  with zero failures and two gated skips. On the live-server simulator
  (no iCloud account, so nothing synced) the medium Continue Reading
  widget was screenshotted on the home screen in all four themes, light
  and dark; Reading Statistics was seen in the widget gallery in
  Screentone only (the gallery kept that cached preview afterwards). The
  simulator was restored to Default/System. Library and Downloads
  selector screenshots were checked on the iPhone. The signed app and
  widget passed export verification. App Store Connect reported Upload
  succeeded at 14:43:30 EST and began processing. Tester availability is
  unverified.

- On 2026-12-04, version 1.4/build 159 (same branch) makes the
  Continue Reading widgets, Control Center control and Continue Reading
  intent follow Home's rail (they had listed only this device's recent
  unfinished books, so reading on Kavita's web reader or another device
  never reached them). It also pages the Library and Downloads library
  selector by server, with bubbles in centered, staggered rows that never
  truncate the selected name. The iPhone 17 Pro full suite passed 534
  tests with zero failures and two gated skips. Two-server fixture UI
  tests passed on iPhone and a single-server screenshot was checked on
  the iPad mini. A signed simulator build against the live Kavita server
  published a widget snapshot matching Home's six series in order, where
  the old logic had nothing (empty local history); no progress changed.
  The widget was not viewed on a home screen. The signed app and widget
  passed export verification. App Store Connect reported Upload
  succeeded at 12:47:54 EST and began processing. Tester availability is
  unverified.

- On 2026-12-04, version 1.4/build 158 on `codex/multiple-kavita-servers`
  adds a rename button to Settings server rows and limits catalog inclusion
  to the trailing checkbox. Library and Downloads share the server selector
  and honor the saved opening server and their separate library defaults.
  On upgrade, a single existing per-server Library default identifies the
  opening server until an explicit choice is saved. The chip row drops the
  divider and series cards put the server name directly under the title.
  The iPhone 17 Pro full suite passed 524 tests with two gated skips and
  the known offscreen EPUB spread timing failure, which passed in isolation.
  All 27 focused catalog, defaults, and download tests passed on iPhone 17
  Pro and iPad mini.
  The first archive attempts failed because Xcode had no signed-in account;
  after sign-in the archive succeeded at 10:29 EST from the unchanged tree.
  The signed export passed app and widget verification (`Build/verify.py`
  now expects version 1.4). App Store Connect reported Upload succeeded at
  10:38:01 EST and began processing. Tester availability is unverified.

- On 2026-12-03, version 1.3/build 155 adds username and password sign-in
  to Kavita setup. The app uses the temporary login token to create a
  dedicated Auth Key and stores the key in Keychain. The password and
  login token are discarded after setup. Auth Key and OPDS URL still
  work. The signed app and widget passed verification. An iPhone 17 Pro
  UI test against a disposable Kavita 0.9.0.2 instance verified rejection
  of a wrong password, successful setup and restoring the connection on
  relaunch. Kavita recorded exactly one new 32-character Tsundoku key.
  The focused Kavita and setup suites passed 47 tests. App Store Connect
  accepted the TestFlight upload at 14:58:24 EST and began processing.
  Tester availability is unverified. The App Store screenshot studio
  under `Build/Shots/remake` re-exported slides 01–03 for each screen
  size without Komga. Settings was recaptured from the original studio
  layout using a Kavita-only fixture. The iPhone Duo Settings capture
  uses its outer display in landscape. The other 15 PNGs are unchanged.
  The verified 24-image package is under `Build/Shots/AppStore/Remade`.

- On 2026-12-03, `codex/kavita-only` was cut from local `main` after
  fetching Forgejo. Version 1.3/build 154 removes the Komga client and
  setup options. Saved Komga profiles are ignored at launch and their
  queued downloads are retired. Kavita profiles keep their server IDs and
  Auth Keys. Legacy bundle, app group, CloudKit, Keychain, background
  session and tracker callback identifiers continue to support upgrades.
  The iPhone 17 Pro and iPad mini suites both hit the known offscreen
  EPUB spread timing failure, which passed in isolation on both.
  The live iPad suite's named fixture had moved into Guild Hunter.
  The updated live catalog, reader content, and EPUB progress round trip
  passed. The test restored the original reading position and verified it
  on Kavita. The iPhone Add Server form showed Kavita-only setup and
  the iPad opened Home with its existing Kavita profile. The signed app
  and widget export passed verification. App Store Connect reported
  Upload succeeded at 11:23:53 EST and began processing. Tester
  availability is unverified.

- On 2026-12-01, Ram asked for a TestFlight of the latest `main`:
  version 1.3/build 153 is build 152 plus the review fixes and tidy-up
  below (no other changes). The iPhone 17 Pro suite passed 524 of 526 with
  zero failures and two gated skips. The fixes' screenshots were checked
  before the merge (iPhone bars identical to build 152, iPad bottom gap
  15 points). The signed export passed app and widget verification. App
  Store Connect reported Upload succeeded at 23:09:22 EST and began
  processing. Tester availability is unverified. The build number change
  is committed on local `main`. At Ram's request every other branch, each
  already merged into `main`, was deleted locally and on Forgejo
  (`claude/concentric-reader-chrome`, `claude/lower-reader-controls`,
  `codex/ipad-landscape-spreads`, `codex/kavita-volume-chapter-tabs`,
  `codex/stable-parallel-downloads`); only `main` remains.

- On 2026-12-01, after build 152, the branch was cleaned up and reviewed
  for Forgejo PR #14 (shipped later in build 153). Code left by the
  reverted island and glass experiments (`ReaderTopBar`, a fill helper)
  was removed; the manga reader matched build 152 pixel for pixel. A code
  review then led to fixes: the EPUB slider could stick on a scrubbed
  section when a prefetched section loaded within one update; the bottom
  bar on iPad and in landscape went back up to 15 points (13 reached the
  home indicator's likely position); taps by the bottom bar's larger
  corners could turn pages; concentric corners now apply only to the two
  chrome bars; a locator from another section could pick the wrong
  contents entry; and titles with stray spaces could repeat. A last
  tidy-up (no behaviour change) passed the EPUB and chrome suites. Stale
  local leftovers were deleted: `Build/` logs, test results, local exports
  and unpacked checks from builds 144 to 148 (their archives stay), old
  UI-test caches in `~/Library/Developer/Xcode/DerivedData`, and the
  build 144 slider harness on both test simulators. `.gitignore` now also
  covers agent and editor folders (`.claude/`, `.codex/`), signing files
  (`*.p8`, `*.p12`, provisioning profiles, certificates), `.env` files,
  logs and dSYMs. On Ram's instruction PR #14 was merged into Forgejo
  `main` and the public GitHub repository was brought up to date (see the
  GitHub note under the remotes below).

- On 2026-12-01, version 1.3/build 152 (same branch) reverts the reader
  bars' Liquid Glass at Ram's request. Both bars and the other reader panels
  are the earlier near-black style again, at 90% black instead of 82% so
  they are only slightly translucent (a blur under the black was tried and
  dimmed the controls). The top bar is the original single row again,
  moved up just under the Dynamic Island: 56 points from the top on an
  iPhone 17 Pro (was 70), measured 5 points below the island. It keeps the
  22-point symbols from build 151. iPad, landscape and notched iPhones
  keep it below the safe area. Everything else from builds 149 to 151
  stays: concentric corners, the lower bottom bar, larger bottom text, the
  section title, the glass slider handle and the held EPUB scrub. The iPad
  mini suite passed 522 of 525 with two gated skips and one offscreen EPUB
  WebKit timing failure (`testRenderReadinessWaitsForRestorationAndLayout
  WithoutFixedDelay`, run alongside the archive), which passed twice alone.
  The chrome and title tests passed, the slider harness passed its six drag
  tests on a black panel (the glass handle now shows the track through it), and
  screenshots on the iPhone 17 Pro and iPad mini checked both readers.
  Dune Messiah and the test books' Kavita progress were unchanged. The
  signed export passed app and widget verification. App Store Connect
  reported Upload succeeded at 16:08:37 EST and began processing. Tester
  availability is unverified.

- On 2026-12-01, version 1.3/build 151 (same branch) follows Ram's review
  of build 150. The top panel keeps wrapping the Dynamic Island, but close,
  the title and the actions are back on one row (now just below the island)
  with larger 22-point symbols. Options with buttons beside the island,
  round button backgrounds, separate glass pieces and a black expanded
  island were mocked up and declined. EPUB's top title is the current
  contents entry over the book (Dune Messiah showed its name twice), and no
  title line repeats the one above it. The panels are untinted dark glass:
  Ram's screenshot showed build 150's bars solid black, which the simulator
  reproduced with Reduce Transparency, and the 50% black tint also made
  them read as black over dark pages. The slider handle becomes glass while
  dragged, as the system slider's did. Releasing an EPUB section scrub no
  longer snaps the handle back while the section loads. The full suite
  passed 524 of 526 with zero failures and two gated skips on the iPhone 17
  Pro and again on the iPad mini with the final code. A temporary slider harness
  passed six drag UI tests with the glass handle. Screenshots on the iPhone
  17 Pro and iPad mini checked both readers, including Dune Messiah
  (Chapter 6, section 14) opened without turning a page; its Kavita
  progress and the other test books' were unchanged. The signed export
  passed app and widget verification. App Store Connect reported Upload
  succeeded at 15:44:26 EST and began processing. Tester availability is
  unverified.

- On 2026-12-01, version 1.3/build 150 (same branch) refines the reader
  chrome at Ram's request. The bottom panel sits a little lower: 17 points
  from the bottom on iPhone (was 21) and 13 on iPad mini (was 16), still
  clear of the home indicator, with 17-point sides on iPhone. On iPhones
  with a Dynamic Island the top panel (`ReaderTopBar`) rises to 7 points
  from the top and sides and wraps the island: close on the left, bookmark
  and options on the right, the title centred below; its top corners follow
  the screen. iPad, landscape and notched iPhones keep the row below the
  safe area. The bottom panel's page label is now subheadline (was caption)
  and its mode line footnote. All reader panels are dark Liquid Glass (50%
  black tint, forced dark appearance) instead of 82% black. A temporary
  harness compared glass tints, island layouts and the show/hide fade
  (smooth, about 0.25 seconds, no pop). The iPhone 17 Pro suite passed 520 of 523
  with two gated skips and one offscreen EPUB WebKit timing failure
  (`testPagedLocatorOpensTheColumnPageContainingTheTarget`), which passed
  twice alone. Screenshots of both readers on the iPhone 17 Pro and iPad
  mini measured the new positions; Kavita progress was unchanged. Simulator
  screenshots omit the Dynamic Island and home indicator, so their
  clearance was checked against their known geometry, not on screen. The signed
  export passed app and widget verification. App Store Connect reported
  Upload succeeded at 15:05:11 EST and began processing. Tester
  availability is unverified.

- On 2026-12-01, `claude/concentric-reader-chrome` (from Forgejo `main`
  `d779907`) prepared version 1.3/build 149. The readers' panels use
  `ConcentricRectangle` with an 18-point minimum, so a panel corner near a
  rounded screen corner follows the display's curve. On the iPhone 17 Pro
  (62-point display corners) the bottom panel's lower corners measure 41
  points (62 minus the 21-point gap) and every other corner stays 18. Both
  panels now sit `ReaderChromeMetrics.panelSideInset` from the sides, equal
  to the bottom gap but never under 16 (21 on iPhone, was 16), so the curve
  stays an even distance from the screen corner. The iPad mini (21.5-point
  corners, 16-point gap) would get 5.5-point concentric corners, so it keeps
  18 and is unchanged. A temporary harness app measured the radii, including
  uniform and no-minimum variants that were not used. The iPhone 17 Pro
  suite passed 518 of 521 with two gated skips and the known offscreen EPUB
  spread timing failure, which passed alone. Screenshots of both readers on
  the iPhone 17 Pro and iPad mini, opened through the pending route without
  turning a page, confirmed the panels; Kavita progress for both books was
  unchanged. Landscape was not checked visually: its panels sit inside the
  side safe areas, away from the corners, so they keep 18-point corners and
  16-point sides. The signed export passed app and widget verification. App
  Store Connect reported Upload succeeded at 14:19:57 EST and began
  processing. Tester availability is unverified.

- On 2026-12-01, version 1.3/build 148 stops restoring the last open reader
  on a cold launch and removes the legacy saved presentation. Reading progress
  remains available when a book is opened again. Progress review fixes preserve
  Kavita reset timestamps, keep the completion state when a reader closes
  without movement, use cached progress for offline EPUBs, and distinguish a
  durable local save from a storage failure during Close. The iPhone 17 Pro
  suite passed 517 tests with two gated skips and the known offscreen EPUB
  spread timing failure, which passed in isolation. The targeted progress
  suite passed 56 tests. Live reader lifecycle checks on iPhone 17 Pro and
  iPad mini confirmed explicit reader launch, a warm return to the open
  reader, and a cold launch to Home. The signed app and widget passed export
  verification. App Store Connect accepted the TestFlight upload at
  13:24:37 EST and began processing. Tester availability is unverified.

- On 2026-12-01, version 1.3/build 147 routes manga and EPUB through the same
  checkpoint flow. Reading, app switching, and book transitions save silently.
  Explicit Close confirms the server or device save and reports a different
  newer server position when applicable. Resume and upload use the same
  pending-checkpoint ordering. Manga and PDF only show the comparison for an
  undated live in-progress page that conflicts with retained local progress
  and has no queued checkpoint to resolve it. Close preserves the observation
  time of the same position, including EPUB layout-only changes. The iPhone 17
  Pro suite passed 514 tests with zero failures and two gated skips. The iPad
  mini passed 512 tests with two gated skips and an offscreen EPUB WebKit
  readiness failure. That case also failed in isolation on iPad and passed on
  iPhone. Live Kavita checks on iPhone confirmed silent app switching and a
  Close confirmation in both readers. Both original test positions were
  restored and read back. The signed app and widget passed verification.
  App Store Connect accepted the TestFlight upload at 11:50:38 EST and began
  processing. Tester availability is unverified.

- On 2026-12-01, version 1.3/build 146 fixes two reading-progress losses.
  The durable queue recognizes when the server echoes a superseded write from
  this device, so its late acknowledgement cannot replace newer queued
  progress. A single-section Kavita EPUB retains its unfinished locator on
  the device and still honors a later remote reset or completion. The exit
  toast identifies the local save. The iPhone 17 Pro suite passed 510 tests
  with zero failures and two gated skips. The iPad mini progress regressions
  passed, and its full run hit the known offscreen EPUB WebKit timing failure,
  which passed in the final iPhone run. A live Kavita check confirmed page 7
  of Fairy Dance Chapter 3 synced after app switching. Its original position
  was restored and read back. The app and widget passed signed export
  verification. App Store Connect accepted the TestFlight upload at
  11:24:47 EST and began processing. Tester availability is unverified.

- On 2026-12-01, version 1.3/build 145 saves the latest reported manga page
  or EPUB position silently if a user scroll or page turn is interrupted by
  leaving the app. EPUB section jumps save as soon as the new section opens.
  Pending checkpoints remain on the device, and foregrounding resumes provider
  retries. The iPad mini suite passed 507 tests with zero failures and two
  gated skips. The iPhone 17 Pro suite hit the known offscreen EPUB WebKit
  timing failure, which passed in the targeted regression run. Live Kavita
  app-switch checks on the iPhone confirmed a new section in Dune Messiah
  and page 5 in Fairy Dance Chapter 3 without closing either reader or showing
  a sync toast. Both test positions were restored and read back from Kavita.
  Their progress update timestamps changed. The app and widget passed signed
  export verification. App Store Connect accepted the TestFlight upload at
  10:20:01 EST and began processing. Tester availability is unverified.

- On 2026-12-01, version 1.3/build 144 discards a scrub preview if the
  drag is cancelled or the reader controls close. A released drag and an
  accessibility adjustment still navigate, and a second manga scrub can
  start immediately with its thumbnail and selection feedback. The iPhone
  17 Pro suite passed 504 tests with two gated skips and one failure in the
  known offscreen EPUB WebKit timing test, which passed alone. A temporary
  slider UI harness passed track taps, consecutive drags, and removing and
  restoring the slider mid-drag on the iPhone 17 Pro and iPad mini. The
  signed App Store export passed app and widget verification. App Store
  Connect accepted the upload at 09:51:09 EST and began processing.
  Tester availability is unverified.

- On 2026-12-01, version 1.3/build 143 (same branch) keeps the readers'
  bottom bar in place while the controls fade in and out. Since build 141
  the bar extended into the home-indicator area with `.ignoresSafeArea`
  inside the chrome, but during the chrome's show/hide transition SwiftUI
  laid it out within the safe area, so it appeared about 35 points high
  and dropped into place when the animation ended (and jumped up before
  fading out). The chrome now sits in `ReaderChromeLayer`, which ignores
  the bottom safe area outside the transition. Simulator screen recordings
  of centre taps, tracked frame by frame, showed the jump before the fix
  and only the existing 98% zoom (a few points) after, in the manga reader
  on the iPhone 17 Pro and iPad mini and the EPUB reader on the iPhone; the
  resting position is unchanged. The full unit suite passed 504 of 506 with
  zero failures and two gated skips on the iPhone 17 Pro. Centre taps only
  toggle chrome, so no progress changed. The signed export passed app and
  widget verification. App Store Connect reported Upload succeeded at
  09:13:04 EST and began processing. Tester availability is unverified.
  A Codex session (XcodeBuildMCP) was working in this repository at the
  same time and ran tests on the shared iPhone simulator and
  `XcodeDerivedData/Tsundoku`, leaving an app without entitlements that
  crashed in CloudKit at launch; this work used a separate derived data
  folder and reinstalled a signed build.

- On 2026-12-01, version 1.3/build 142 (same branch) makes the reader
  slider's handle smaller. iOS 26's system slider handle (about 37 × 24
  points) cannot be resized (`controlSize` has no effect), so both readers'
  page and section sliders are now `ReaderPageSlider`: a 28 × 18-point
  handle on a 4-point track, in a 31-point row (the system slider's height,
  so the panel keeps its size and position). A drag must start within 22
  points of the handle's centre, so a track tap never jumps. The track,
  previously invisible on the black panel in light mode, now shows. The
  full unit suite passed 503 of 506 with the known EPUB WebKit timing
  failure (it passed alone) and two gated skips on the iPhone 17 Pro. A
  temporary harness app with the slider alone passed drag, near-miss grab,
  track tap, clamping and accessibility-role UI tests on the iPhone 17 Pro
  and iPad mini. In the real manga reader a drag moved Fairy Dance Chapter
  3 from page 1 to 24 and a track tap did not; Kavita recorded page 24, and
  the chapter was then marked unread again (`pageNum` 0, which now has a
  progress row dated 2026-12-01 where it previously had none). Screenshots
  confirmed both readers' panels on both devices. Old Tsundoku build data in
  `/Volumes/Samsung 2TB/AI/XcodeDerivedData` (about 30 GB) and
  `generated_images/` were deleted.
  The signed export passed app and widget verification. App Store Connect
  reported Upload succeeded at 08:21:04 EST and began processing. Tester
  availability is unverified.

- On 2026-11-30, `claude/lower-reader-controls` (from Forgejo `main`
  `4f5b9e1`) prepared version 1.3/build 141. Both readers' bottom control
  panel now sits level with iOS 26's tab bar: 21 points from the bottom
  edge on iPhone (was 40) and 16 on iPad mini (was 26), clear of the home
  indicator. Only its position changed. The full unit suite passed 501 of
  503 with zero failures and two gated skips on the iPhone 17 Pro.
  Screenshots on the iPhone 17 Pro and iPad mini measured the panel in both
  readers, using unread SAO Progressive 6 and Fairy Dance Chapter 3 opened
  through the widget pending route without turning a page; Kavita progress
  stayed unread and no saved reader session remains. The signed export
  passed app and widget verification (`Build/verify.py`). App Store Connect
  reported Upload succeeded at 23:15:23 EST and began processing. Tester
  availability is unverified.
  The same branch cleaned the repository: it removed the shipped theme
  exploration (`design_ideas/`), the build 133 save-scope mockup (`work/`),
  and two App Store Connect screenshots that showed account details
  (`Integration/Completion119/*.jpg`). `.gitignore` now also covers
  `mal_cred.txt`-style files, `generated_images/`, `.handoff/`, `*.xcresult`
  and `*.ipa`. Ignored local leftovers were deleted (about 22 GB): old
  DerivedData and archive build folders in the repository root, and
  everything in `Build/` except the export options, `verify.py`, `Shots/`
  (App Store screenshot studio), the `Scripts` link, and archives from build
  67 onwards.
  Build 140 (minimal floating reader chrome from a mockup in
  `generated_images/`, since deleted) was uploaded to TestFlight earlier that day, but Ram
  rejected the design; its branch `claude/minimal-reader-settings` was
  deleted unmerged and `main` never had it.

- On 2026-11-30, version 1.3/build 139 (same branch) adds the Library's
  library selector to Downloads, filtering unfinished and downloaded books
  by library, with a per-server "Downloads library" default in Settings (All
  Libraries unless changed). Komga books now keep their library ID; older
  downloads without one use their series' cached library. The chip row keeps
  the selected library in view on both screens. The full unit suite passed
  500 of 502 with zero failures and two gated skips on the iPad mini (an
  iPhone run hit the known EPUB WebKit timing failure, which passed alone). A
  temporary UI test on the iPhone 17 Pro and iPad mini filtered three
  downloads (Books, Light Novels, Manga), showed an empty library, opened
  with a Settings default after relaunch while the Library kept its own,
  then restored the default to All Libraries, removed the downloads, and was
  deleted. The signed export passed app and widget verification. App Store
  Connect reported Upload succeeded at 14:41:52 EST and began processing.
  Tester availability is unverified.
  On Ram's instruction, `claude/reader-downloads-refresh` (builds 133–139)
  was then merged into Forgejo `main` through PR #11.

- On 2026-11-30, version 1.3/build 138 (same branch) adds the Library's A–Z
  index to Downloads, below the On This Device bar, jumping to downloaded
  series. Downloaded series now sort like the Library, ignoring a leading
  article. Covers on Library and Downloads sit 4 points from the index
  column (was 8). The full unit suite passed 498 of 500 with zero failures
  and two gated skips on the iPad mini (an earlier iPhone run hit the known
  EPUB WebKit timing failure, which then passed alone). UI tests on the
  iPhone 17 Pro and iPad mini confirmed the Downloads index, its spacing and
  letter jump, the Library gap and banner, and the build 136 download checks,
  then removed their downloads (Archangel's Kiss, SAO Progressive 6). The
  signed export passed app and widget verification. App Store Connect
  reported Upload succeeded at 13:59:49 EST and began processing. Tester
  availability is unverified.

- On 2026-11-30, version 1.3/build 137 (same branch) removes the stutter
  while downloads run. Each finished page had saved its record on the main
  actor, run a full queue pass and redrawn every downloads screen, including
  hidden tabs. Progress from background callbacks is now written at most
  twice a second (completion still writes at once). A finished page refills
  only its own book. URLSession tasks are created off the main thread, EPUB
  sections are sanitized off it, and download paths no longer recreate their
  folder per page. A simulator profile with seven volumes downloading
  measured the main thread at 69% busy on an idle series page before and 11%
  after, and 76% before versus 16–23% after while scrolling. Library covers
  sit 8 points from the alphabet index (was 16). The full unit suite passed
  497 of 499 with zero failures and two gated skips. UI tests on the iPhone
  17 Pro and iPad mini passed (download, Home badge, Library banner and gap)
  and removed their downloads. The signed export passed app and widget
  verification. App Store Connect reported Upload succeeded at 13:04:55 EST
  and began processing. Tester availability is unverified. See the build 137
  section of `Integration/READER_DOWNLOADS_BUILD_133.md`.

- On 2026-11-30, version 1.3/build 136 (same branch) adds a Downloads row to
  Home (newest download first; cards open the downloaded-series page). A
  Continue Reading card shows a download badge when the book its play
  button resumes is on the device (any downloaded book when the resume book
  is unknown), directly below the unread count when there is one. Downloaded
  series missing from the catalog cache stand in on Continue Reading so
  offline reading still appears. Section headers sit 16 points above their
  rows (was 28). Downloaded covers wider than 2:3 no longer overflow their
  cards on Home, the Downloads grid, or the downloaded-series page. The
  full unit suite passed 494 of 496 with zero failures and two gated skips.
  A temporary UI test on the iPhone 17 Pro and iPad mini downloaded
  Archangel's Kiss (no reading progress changes), confirmed the badge under
  Guild Hunter's unread count, the Downloads row and its downloaded-series
  page, then removed the download. The signed export passed app and widget
  verification. App Store Connect reported Upload succeeded at 10:16:56 EST
  and began processing. Tester availability is unverified.

- On 2026-11-30, version 1.3/build 135 (same branch) makes the Library
  selector banner span the full width. The A–Z index's 30-point column was
  reserved with a scroll-content margin that also narrowed the banner; the
  margin now applies only to the catalog, and the index starts below the
  banner so its letters never overlap it. The full unit suite passed 492 of
  494 with zero failures and two gated skips. A temporary UI test confirmed
  the banner reaches the edge in Series and Collections on the iPhone 17 Pro
  and iPad mini (portrait and landscape), with the index below the banner
  and covers clear of the index. The signed export passed app and widget
  verification. App Store Connect reported Upload succeeded at 09:42:34 EST
  and began processing. Tester availability is unverified.

- On 2026-11-30, version 1.3/build 134 (same branch) pads EPUB pages by the
  top and bottom safe area so section starts clear the Dynamic Island in both
  layouts. Easing a section pull back below the threshold now cancels it, and
  vertical manga changes chapters on release instead of mid-drag. The arrow
  is thinner, longer when flat, bends less, and is clearly visible early. Body
  text styled with classes and fixed sizes (Angels' Blood's `div.tx` with
  `font-size:small`) now follows size, line height, alignment and indent, and
  other fixed sizes rescale with it. Unread badges appear only for real
  multi-book counts; Kavita lists recorded every series as one book, so every
  unread cover showed "1". The full unit suite passed 492 of 494 with
  zero failures and two gated skips. Island padding, class-styled typography,
  pull cancellation thresholds, and vertical manga's release transition passed
  live on the iPhone 17 Pro and iPad mini, using unread books (Archangel's
  Kiss, Fairy Dance) that were reset to unread afterwards. The signed export
  passed app and widget verification. App Store Connect reported Upload
  succeeded at 00:48:04 EST and began processing. Tester availability is
  unverified. See the build 134 section of
  `Integration/READER_DOWNLOADS_BUILD_133.md`.

- On 2026-11-29, `claude/reader-downloads-refresh` (from Forgejo `main`
  `c558476`, plus a commit recording the shipped build 132 working tree)
  prepared version 1.3/build 133. Vertical EPUB sections and manga chapters
  draw a line that bends into an arrow as the reader pulls past the edge.
  Both reader settings forms use one Liquid Glass Save button that then asks
  This Series or Globally. EPUB internal links (Kavita `kavita-page`/
  `kavita-part`) now navigate, and chapter headings that link to the contents
  page go there; the EPUB title opens Sections. Downloads is a Library-style
  cover grid with an unfinished-downloads section that hides when empty,
  multi-select deletion, and a downloaded-series page. Series rows show
  inline download progress, range selection auto-scrolls near the edges, and
  Settings can keep the iPhone tab bar expanded. A minimal reader chrome was
  mocked up, not built. See `Integration/READER_DOWNLOADS_BUILD_133.md`.
  The full unit suite passed 486 of 488 tests with zero failures and two
  gated skips on an iOS 26.5 iPad mini. Live UI checks passed on new iOS 26.5
  iPhone 17 Pro and iPad mini simulators: both Save scope dialogs, title to
  Sections, a Contents-page link (Section 6 to 13), the vertical pull arrow
  moving back a section, range auto-scroll, inline progress, bulk deletion
  hiding the active section, a completed download in the grid, and Keep Tab
  Bar Expanded (iPhone). Dune Messiah's Kavita checkpoint was restored to its
  original page and locator; One Piece was unchanged. A Kavita EPUB resource
  returned 403 while downloading Dune Messiah (server side, unchanged code).
  The signed export passed app and widget verification. App Store Connect
  reported Upload succeeded at 00:00:55 EST on 2026-11-30 and began
  processing. Tester availability is unverified.

- On 2026-11-26, version 1.3/build 132 added a letter bubble that follows
  the active row of the Library alphabet index while dragging. The series
  bulk selection panel now uses native Liquid Glass and is centered at a
  maximum width of 480 points. The full simulator suite passed 471 tests
  with zero failures and two gated skips. Alphabet jumps and bulk selection
  passed on iPhone and iPad, and the signed App Store export passed app and
  widget verification. App Store Connect accepted the TestFlight upload at
  04:06:50 EST and began processing. Tester availability is unverified.

- On 2026-11-26, version 1.3/build 131 added a right-edge A–Z index in the
  Library. It uses provider sort titles for Series, pages forward when a
  target has yet to load, and indexes Collections and Readlists by name.
  Series rows now put the read status after the actions menu. Bulk mode
  adds Select All, Select Unread, and range drags from selection circles.
  Bulk selection follows the visible Volumes or Chapters tab. The full
  simulator suite passed 471 tests with zero failures and two gated skips.
  Series jumps, row layout, and bulk selection passed on iPhone and iPad.
  The Collections index passed on iPad. Readlists had no entries on the
  test server, so only its empty state was checked.
  App Store Connect accepted the upload at 00:03:05 EST and began
  processing. Tester availability is unverified.

- On 2026-11-25, version 1.3/build 130 removed About Storage and the app
  name row. Synchronization, Reading Statistics, and Reset now put
  explanatory details under collapsed disclosures next to the relevant
  controls and status. The full simulator suite passed 468 tests with zero
  failures and two gated skips. Settings UI checks passed on iPhone and iPad.
  App Store Connect accepted the upload at 23:43:38 EST and began processing.
  Tester availability is unverified.

- On 2026-11-25, version 1.3/build 129 added a confirmation before saving
  reader changes globally. Cancel keeps the preview open. Settings → Storage
  moved catalog caching and device-only download details into a collapsed
  About Storage group. The full simulator suite passed 468 tests with zero
  failures and two gated skips. The confirmation, cancel path, and storage
  disclosure passed iPhone and iPad UI checks. App Store Connect accepted
  the upload at 23:36:13 EST and began processing. Tester availability is
  unverified.

- On 2026-11-25, version 1.3/build 128 moved Save Changes to the top of both
  in-reader settings forms. Both rows are visible on open and become enabled
  after an edit on iPhone and iPad. The full simulator suite passed 468 tests
  with zero failures and two gated skips. App Store Connect accepted the
  upload at 23:22:10 EST and began processing. Tester availability is unverified.

- On 2026-11-25, version 1.3/build 127 moved the in-reader save actions
  into a native Save Changes section in both forms. The series and global
  save rows share the surrounding settings' group styling and dividers.
  The full simulator suite passed 468 tests with zero failures and two
  gated skips. Both forms passed save-row and Discard checks on iPhone
  and iPad. App Store Connect reported Upload succeeded at 23:15:22 EST
  and began processing. Tester availability is unverified.

- On 2026-11-25, version 1.3/build 126 added live preview with Save for This
  Series, Save Globally, and Discard in both readers. Series overrides are
  scoped by server, series, and reader type. They store only edited fields;
  a global save promotes those fields and clears their overrides for the
  current series. A reading-list transition into a different series resolves
  its preferences before showing the new item. Saving a preset from an EPUB
  preview stores the preset without changing the defaults.
  The full simulator suite passed 468 tests with zero failures and two gated
  skips. Both reader panels passed save-choice and discard UI checks on
  iPhone and iPad. App Store Connect reported Upload succeeded at 22:18:30 EST
  and began processing. Tester availability is unverified.

- On 2026-11-25, version 1.3/build 125 added Settings → Reader Defaults for
  Manga & Comics and EPUB Books. Both screens edit the existing global values
  that the respective readers use, including EPUB presets. The in-reader
  panels explain that changes also update those defaults. The iPhone unit
  suite passed 466 tests with zero failures and two gated skips, and both
  defaults screens passed navigation and control checks on iPhone and iPad.
  A local Release archive was created. App Store export was blocked by Apple's
  pending Program License Agreement and unavailable distribution signing.
  No TestFlight upload occurred.

- On 2026-11-12, `claude/theme-refinement` prepared version 1.3/build 124 at Ram's request: the series sort control sits about 10 points closer to the header card (its 44-point hit target is unchanged). The full iPhone simulator suite passed 466 tests with zero failures and two gated skips. App Store Connect reported Upload succeeded at 11:18:36 EST and began processing; tester availability is unverified. No public App Store submission was made.

- On 2026-11-11, `claude/theme-refinement` (from Forgejo main `b44f889`) prepared version 1.3/build 123 at Ram's request. Kissa, Spectrum and Screentone navigation titles now use the theme display face (Default keeps system titles), Kissa has a cached paper-grain texture and Screentone a halftone texture, header symbols and active star/pin states carry the accent, Spectrum Settings uses a vivid blue, and theme picker cards preview each theme. The full iPhone simulator suite passed 466 tests with zero failures and two gated skips. App Store Connect reported Upload succeeded at 19:10:31 EST and began processing; tester availability is unverified. No public App Store submission was made. See `Integration/THEME_REFINEMENT_BUILD_123.md`.

- On 2026-11-11, `codex/kavita-volume-chapter-tabs` prepared version 1.3/build 120 for Ram's requested TestFlight trial. The branch adds mixed-series Volumes/Chapters tabs and scopes bulk selection to visible entries. Version 1.2 had already been publicly released, so the marketing version was raised. The full iPhone simulator suite passed 461 tests with zero failures and two gated skips; Release analysis and signed app/widget package verification passed. App Store Connect reported Upload succeeded at 15:39:17 EST and began processing. Tester availability and group assignment were not verified because the browser session required sign-in. No public App Store submission was made. See `Integration/KAVITA_TABS_BUILD_120.md`.

- Snapshot date: 2026-11-07.
- Version 1.2/build 119 fixes EPUB checkpoints prematurely completing when the
  final section is entered. Explicit reader completion now overrides the generic
  final-page inference for EPUB; image/PDF completion remains unchanged. A
  deliberate forward boundary confirms a one-spread final section, including
  offline reading, and that confirmation survives layout-only changes. One-section
  Kavita EPUBs no longer misuse raw page one as a partial-progress sentinel.
  Ram authorized fixing the issue, committing, merging this working branch into
  Forgejo main, TestFlight distribution, and public App Store submission. Version
  1.2 retains the approved screenshot sets and review credentials. Both complete
  simulator suites passed 459 tests with zero failures and two gated skips each;
  Release analysis passed. The branch is
  merged and pushed to Forgejo main at `d340312`. After Ram restored Xcode
  Apple Account sign-in, distribution export and full signed-package verification
  passed. App Store Connect accepted version 1.2/build 119 at 21:44:37 EST on
  2026-11-07 and processing completed successfully. Both existing internal
  TestFlight groups have access; external group dokusha is Waiting for Review
  with automatic tester notification. Public App Store submission was accepted
  at 21:48 EST and is Waiting for Review, with automatic release to all users
  after approval. See `Integration/EPUB_COMPLETION_BUILD_119.md`.
- Build 118's upload transport succeeded, but Apple subsequently rejected its
  binary with ITMS-90186 (closed version 1.1 train) and ITMS-90062 (version must be
  higher than approved 1.1). It was not installable through TestFlight. New
  releases after public approval must raise MARKETING_VERSION as well as the
  build number; app and widget versions must match the new App Store draft.
- `codex/ipad-landscape-spreads` starts from Forgejo main `c45a98e`
  (2026-10-29, nine days old at task start) and prepares version 1.1/build 118.
  Ram requested implementation, commits, simulator/live Kavita validation, and
  TestFlight upload. The branch includes the existing Duo reading-position
  fixes as prerequisites and retains the final calico icon from released build
  117. EPUB has a persisted Two pages in landscape option (default on) for
  paged iPad windows at least 700 points wide and wider than tall. Whole-spread
  turns and exact final offsets include an odd final column. Manga retains its
  Automatic/One page/Two pages choices, shows page ranges, keeps fitted wide
  scans full width, and checkpoints both displayed pages on deliberate turns.
  Final iPadOS 26.5 suite: 454 passed, zero failures, two gated skips (one test
  has dynamic parameter cases). iOS 27.1 coverage passed with the existing
  offscreen WebKit timing retries documented in the validation notes. Live
  iPadOS 26.5 Kavita checks passed; original manga
  and EPUB page/locator values were restored and independently read back.
  Final Release analysis and signed archive/export verification passed. App
  Store Connect accepted version 1.1/build 118 at 18:31:25 EST on 2026-11-07 and
  initially reported processing; the later rejection is recorded above. No public
  App Store submission was performed for build 118. See `Integration/IPAD_SPREADS_BUILD_118.md`.
- Version 1.1/build 117 became Ready for Distribution on 2026-11-07 after Ram's
  explicit public App Store submission. Build 118 was authorized for TestFlight
  only at that time. Ram has now authorized version 1.2/build 119's public
  App Store submission.
- `duo-support` is the ongoing iPhone Duo development branch, created from
  Forgejo `main` at `c45a98e`. Ram explicitly requested local development and
  incremental commits, with no TestFlight uploads until instructed at that time.
  That branch was subsequently packaged in uploaded/released build 117. The first change preserves image-page/vertical anchors
  and EPUB paragraphs across viewport resizing, and moves final checkpoint
  toasts to explicit Close actions. The final Duo suite passed 447 tests with
  zero failures and two gated skips; Release analysis and signed Debug launch
  passed. Live Kavita fold checks passed with original page/locator values
  restored. Validation is documented in
  `Integration/DUO_READING_POSITION.md`.
- The current host has Xcode 27.1 (27A9275) and an iOS 27.1 iPhone Duo
  simulator, `06684FC9-C971-4158-8C68-19CE63841FF3`. Device Hub
  (`com.apple.dt.Devices`) exposes Closed, Partially Open, and Open controls.
  The older simulator/toolchain inventory below is historical. The Duo retains
  a live Kavita connection established for this validation; preserve its setup.
- Version 1.1/build 116 on `codex/readable-book-descriptions` fixes raw HTML in
  book/series and reading-list descriptions, including existing cached summaries.
  Display-time libxml2 parsing strips markup, preserves paragraph/line breaks,
  decodes entities once and preserves literal comparisons in plain prose.
  Provider metadata remains unchanged. The final iPhone suite passed 445 with
  zero failures and two gated skips; populated iPhone/iPad checks and Release
  analysis passed. Signed final-source Debug apps launched at Add Server on both
  preserved simulators. Signed archive and separate App Store export checks
  passed. App Store Connect accepted build 116 at 15:40:46 EDT on 2026-10-22
  and began processing; tester availability is unverified. See
  `Integration/BOOK_DESCRIPTION_BUILD_116.md`.
- Version 1.1/build 115 continues `codex/stable-parallel-downloads` and PR #7.
  Downloads show per-book and combined foreground payload rates in Mbps, keep
  a collapsible stable queue, and separate completed books into independently
  expandable server/series groups in reading order. Rates use coalesced native
  byte deltas and monotonic sampling without writing progress or reordering.
  Final tests passed 439 with zero failures and two gated skips after the known
  WebKit timing retry. Phone/iPad UI and XXXL checks passed, including volume
  opening and individual deletion. Release analysis and signed archive/export
  checks passed. Final signed Debug apps launched at Add Server on both
  preserved simulators. App Store Connect accepted build 115 at 17:19:40 EDT
  on 2026-10-19 and began processing; tester availability is unverified.
  See `Integration/DOWNLOAD_LIBRARY_BUILD_115.md`.
- Branch `codex/stable-parallel-downloads` starts from Forgejo main `9ff7c86`
  (build 113) and prepares version 1.1/build 114. Downloads keep a migrated,
  durable FIFO order with active books first. A Settings limit of 1–6 parallel
  books (default 3) controls immediate persisted queuing, independent package
  preparation and bounded background-transfer windows. Pause/resume, failure,
  removal, completion, limit changes and saved-server relaunch restoration
  reconcile the queue. Final-source iPhone tests passed 431 with zero failures
  and two gated skips after the documented WebKit timing retry; Release
  analysis passed. Populated phone/iPad UI and XXXL checks passed; production
  signed Debug apps launched at Add Server on both preserved simulators.
  Signed archive and separate App Store export checks passed. App Store Connect
  accepted build 114 at 16:47:25 EDT on 2026-10-19 and began processing;
  tester availability is unverified. Forgejo PR #7 is open.
  See `Integration/DOWNLOAD_QUEUE_BUILD_114.md`.
- Forgejo `main` at `958241e` includes version `1.1`, build `112`.
  Branch `codex/streamline-tracker-navigation` starts from that commit and prepares
  build `113`: accounts and attention share one page, series tasks open directly,
  and automatic file mappings appear in the editor with search. Deepest distinct
  tracker route drops from 10 transitions to 7; direct manual search drops from
  9 to 6. Full production-source tests passed 419 with zero failures and two gated
  skips after the documented WebKit timing retry; Release analysis and signed
  distribution checks passed. Populated iPhone/iPad and XXXL checks passed; final
  Debug apps launched at Add Server on both current simulators. App Store Connect
  accepted build 113 at 19:24:31 EDT on 2026-10-15 and began processing; tester
  availability is unverified. See `Integration/TRACKER_NAVIGATION_BUILD_113.md`.
- Build 112 scopes AniList entry reads to the authenticated account, including
  test-harness baseline/cleanup reads. Unchanged active mapping saves retain
  accepted progress decisions and queued retries; changed identity, rule, totals,
  exclusion policy and paused/review links still reconcile. The final iPhone
  suite passed 419 tests with zero failures and two gated skips; Release analysis
  was clean. Signed Debug builds launched at Add Server on the current iPhone
  and iPad simulators. Signed archive/export verification passed; App Store
  Connect reported Upload succeeded at 10:33:31 EDT on 2026-10-15 and began
  processing build 112. Tester availability is unverified. See
  `Integration/TRACKER_ACCOUNT_PROGRESS_BUILD_112.md`.
- Build 111 repairs Resolve-for-me leftovers: interrupted searches retry with
  pacing, persisted cooldowns and original choices; duplicate links use one
  newest saved decision; exact complete live catalogs reconcile stale cached
  file exceptions. Newer manual decisions and remote-conflict safety remain
  intact. The result says series checked and reports remaining attention.
  Final-source iPhone tests passed 414 with zero failures and two gated skips;
  three isolated phone and four iPad UI scenarios passed. Final Release analysis,
  signed Debug launches and separate archive/export checks passed. App Store
  Connect accepted build 111 at 10:04:24 EDT on 2026-10-15 and began processing;
  tester availability is unverified. PR #4 remains unmerged and the original
  checkout is preserved. See
  `Integration/TRACKER_RESOLUTION_LEFTOVERS_BUILD_111.md`.
- Build 110 requests iOS 26 continued processing for user-started tracker
  resolution, with system progress/cancellation and a finite UIKit fallback.
  Engine-owned workers span navigation/backgrounding; utility-encoded local
  checkpoints preserve remaining targets and original choices. The existing
  action becomes Resume resolving after interruption, without automatically
  overriding system cancellation. Final-source iPhone tests passed 402 with zero
  failures and two gated skips. All 13 existing phone UI scenarios plus background
  fallback and Resume passed; five focused iPad UI scenarios passed. Simulator
  continued-processing admission returned documented unavailable error 1, so
  sustained native background execution/system Live Activity/lock-screen behavior
  still need physical-device TestFlight verification. Release analysis, final
  Debug launches and signed distribution checks passed. App Store Connect accepted
  build 110 at 09:26:03 EDT on 2026-10-15 and began processing. PR #4 is updated;
  the original checkout remains untouched.
  See `Integration/TRACKER_BACKGROUND_RESOLUTION_BUILD_110.md`.
- Build 109 adds compact resolution progress above the native tab bar across
  tabs and series screens, hidden in the reader and removed at completion.
  Scoped catalog preparation and ordered link encoding run off the main actor;
  coalesced background projections replace repeated view-body catalog decoding.
  A focused 12,000-file simulator preparation workload reduced the longest main-
  actor heartbeat gap from 243.8 to 12.0 ms (not a device frame-rate guarantee).
  Final production-source tests passed 396 with zero failures and two gated
  skips; all 13 populated UI scenarios passed on iPhone and iPad, including
  reader hiding, completion and XXXL. Release analysis and signed distribution
  checks passed; final-source Debug apps launched on both preserved simulators.
  App Store Connect accepted build 109 at 08:37:39 EDT on 2026-10-15 and began
  processing. Forgejo PR #4 is updated; the original checkout remains untouched.
  See `Integration/TRACKER_RESOLUTION_RESPONSIVENESS_BUILD_109.md`.
- Build 108 combines build 103's exception ordering, bounded chapter/volume
  choices, refreshed totals and series navigation with the unified attention
  and simplified management work from builds 104–107. The initial iPhone suite
  passed 391 tests with zero failures and two gated skips. All 11 populated UI
  scenarios passed per device, including XXXL checks; Release analysis is clean.
  Final-source Debug apps launched on both preserved simulators. TestFlight
  distribution checks passed; App Store Connect accepted build 108 at 19:25:30
  EDT on 2026-10-14 and began processing. Forgejo PR #4 includes the combined
  changes.
  See `Integration/TRACKER_CHOICES_INTEGRATION_BUILD_108.md`.
- Build 107 implements the five tracker-management UI simplifications: whole
  account cards, one filtered attention queue, collapsed Waiting/Skipped,
  concise series summaries with Resolve/manual review, and secondary More/
  Advanced controls. Saved mapping values remain independent per tracker.
  The final iPhone suite passed 386 tests with zero failures and two gated
  skips; eight in-memory UI scenarios passed per device including XXXL layouts.
  Release analysis is clean and final-source Debug apps launched on both
  preserved simulators. Signed distribution checks passed; App Store Connect
  accepted build 107 at 18:23:00 EDT on 2026-10-14 and began processing. See
  `Integration/TRACKER_MANAGEMENT_UI_BUILD_107.md`.
- Build 106 adds scoped Resolve for me/Resolve all for me actions with ranked
  plausible matching, explicit file exclusions, remembered future exclusions,
  reversible progress pauses, conservative completion, and queued recovery from
  temporary outages/rate limits. Tracker conflicts preserve the remote entry;
  later resolved-link writes also check remote progress before sending. Link
  intent and cooldowns survive restoration. The final iPhone suite passed 385
  tests with zero failures and two gated skips; in-memory phone/iPad and XXXL
  checks passed. Release analysis and signed distribution checks passed. App Store
  Connect accepted build 106 at 17:49:17 EDT on 2026-10-14 and began processing. See
  `Integration/TRACKER_RESOLVE_FOR_ME_BUILD_106.md` for behavior and UI suggestions.
- Build 105 gives each tracker a separate native Settings card with full-width
  Account/Needs attention rows and live attention counts beside their chevrons.
  Sync Problems Retry All shows busy/progress/result feedback, runs one paced
  batch at a time, and preserves server-directed 429 cooldowns across relaunch.
  The final iPhone suite passed 364 tests with zero failures and two gated skips;
  populated iPhone/iPad and Accessibility XXXL checks passed. Temporary fixtures
  were removed; Release analysis and signed distribution checks passed. App Store
  Connect accepted build 105 at 11:54:22 EDT on 2026-10-14 and began processing. See
  `Integration/SETTINGS_RETRY_BUILD_105.md`.
- Build 104 consolidates tracker matching, progress/mapping review, file
  exceptions, and pending/failed updates into a series-grouped Needs attention
  destination with both trackers visible. Manual conflict links no longer need
  a scanner record to access recovery. Final-source iPhone tests passed 357
  with zero failures and two credential-gated skips. Populated standard and
  Accessibility XXXL checks passed on iPhone and iPad; release analysis is clean.
  Temporary fixtures were removed and signed final-source builds launched at
  Add Server on both current simulators. The signed archive and local export
  passed distribution checks; App Store Connect reported Upload succeeded at
  10:50:20 EDT on 2026-10-14. TestFlight processing follows upload acceptance.
  See `Integration/TRACKER_ATTENTION_BUILD_104.md`.

- Build 103 surfaces unmatched tracker files first and replaces known-total
  numeric entry with searchable chapter/volume choices. Exact-ID metadata reads
  refresh the totals and unknown totals remain explicit. Settings Account and
  Review now use explicit routes, fixing a reproduced shared-row double push;
  review lists and details offer Open Series. The final configured iPhone suite
  passed 351 tests with zero failures and two credential-gated skips. In-memory
  mapping/navigation checks passed on iPhone and iPad; populated iPhone checks
  confirmed both trackers' distinct account/review destinations. Temporary
  fixture routes were removed and signed final-source builds launched at
  iPhone Home/iPad Add Server. Release analysis was clean; the signed archive
  and separate local App Store export passed distribution checks. App Store
  Connect reported "Upload succeeded" at 19:11 EDT on 2026-10-05 and began
  processing build 103. No live link or progress was deliberately changed. See
  `Integration/TRACKER_EXCEPTION_NAVIGATION_BUILD_103.md`.
- Build 102 defaults tracker progress mapping to automatic chapter/volume
  detection from filenames and Kavita metadata, including mixed catalogs.
  Users edit only exceptions or leave extras unlinked; new files are detected
  by the saved rule. Existing manual values are preserved, with a one-action
  option to fill remaining files automatically. Complete-live-snapshot and
  remote-conflict gates remain intact. The final configured iPhone suite passed
  346 tests with zero failures and two credential-gated skips; generic Release
  simulator analysis was clean. In-memory exception flows passed on both
  preserved simulators. The temporary fixture was removed, final-source signed
  Debug builds launched at iPhone Home/iPad Add Server, and the signed archive
  plus separate local App Store export passed distribution checks. App Store
  Connect reported "Upload succeeded" at 14:50 EDT on 2026-10-05 and began
  processing build 102. No live link, reader checkpoint, or tracker entry was
  deliberately changed. See `Integration/AUTOMATIC_TRACKER_MAPPING_BUILD_102.md`.
- Build 99 makes tracker progress-mapping Save visibly busy while its link and
  reconciliation work completes, prevents a second action during that wait,
  and closes the mapping sheet after a successful save. Errors keep the sheet
  open. Match Review retains the specific saved-for-review explanation after
  its nested mapping sheet closes. The configured-iPhone suite passed 325 tests
  with zero failures and two credential-gated skips; generic Release simulator
  analysis was clean. Signed Debug builds launched on the preserved iPhone and
  iPad simulators; interactive UI inspection was unavailable because the host
  exposed no simulator controls. The signed archive and separate local App Store
  export passed distribution checks. App Store Connect reported "Upload
  succeeded" at 08:58 EDT on 2026-10-05 and began processing build 99. No
  tracker or content-server progress was changed. See
  `Integration/TRACKER_MAPPING_SAVE_BUILD_99.md`.
- Build 98 collapses duplicate Kavita chapter IDs that point to one physical
  whole-volume archive within the same volume. This fixes the live 28-volume
  `Yamada-kun to 7-nin no Majo` catalog showing 28 additional `Chapter 7`
  rows and apparently missing later volumes. Existing progress on either
  duplicate stays attached to its provider chapter ID, reader navigation skips
  hidden duplicates, visible counts reflect the deduplicated list, and a
  successful refresh removes obsolete cached rows. Settings' Setup and iCloud
  metadata statuses now use compact text values. The complete configured-
  iPhone suite passed 325 tests with zero failures and two credential-gated
  skips; generic Release simulator analysis was clean. A signed Debug app
  launched with preserved Home data, and a signed archive plus separate local
  App Store export passed distribution checks. App Store Connect rejected the
  initial build 95 upload because build 97 already existed; the identical
  source was rearchived as build 98, and App Store Connect reported "Upload
  succeeded" at 08:21 EDT on 2026-10-05 before beginning processing. The host
  was locked, so an interactive Settings screenshot could not be captured.
  See `Integration/DUPLICATE_KAVITA_VOLUME_BUILD_98.md`.
- Build 94 adds Libron as an EPUB font choice with regular, italic, bold, and
  bold italic WOFF2 faces bundled for offline reading. The four faces load through
  a dedicated allowlisted WebKit scheme and EPUB CSP entry; the selected font
  retains system fallbacks for characters outside Libron's coverage. The bundled
  SIL OFL notice is included in the app. The two new font tests passed, including
  WebKit loading all four styles. An initial focused run and a standalone run
  encountered the documented offscreen WebKit positioning flake; the complete
  configured-iPhone suite subsequently passed 323 tests with zero failures and
  two credential-gated skips. Fresh generic Release simulator analysis passed.
  A signed archive and separate local App Store export passed font/license
  inclusion, ZIP integrity, Apple Distribution app/widget signatures,
  production entitlements, version/build and dSYM UUID matching, raster icons,
  encryption declaration, and private-file checks. App Store Connect reported
  "Upload succeeded" at 13:05 EDT on 2026-10-04 and began processing version
  1.1 build 94. No reader was opened and no provider or tracker state changed.
  See `Integration/LIBRON_BUILD_94.md`.
- Build 93 replaces the hard top scroll-edge cutoff throughout the app shell
  with iOS 26's native soft scroll-edge effect. The modifier lives above the
  configured and onboarding navigation branches, so Home, Library, Search,
  Downloads, Settings, pushed screens, and Add Server inherit one consistent
  progressive blur without per-screen overlays. The focused navigation suite
  passed 3 tests; after the documented offscreen WebKit timing test passed alone,
  the complete configured-iPhone suite passed 321 tests with zero failures and
  two credential-gated skips. Fresh generic Release simulator analysis completed
  without diagnostics. Signed final-source Debug builds launched on the preserved
  iPhone and iPad simulators; the scrolled iPhone Library showed the progressive
  top blur with its centered segmented control intact, and iPad Add Server kept
  its native layout. The signed archive and separate local App Store export
  passed integrity, Apple Distribution app/widget signatures, production push,
  CloudKit, TestFlight and App Group entitlements, disabled debug entitlement,
  matching app/widget versions and dSYM UUIDs, raster icons, encryption
  declaration, and private-file checks. App Store Connect reported "Upload
  succeeded" at 20:46 EDT on 2026-10-03 and began processing version 1.1 build
  93. No reader was opened and no provider or tracker state changed. See
  `Integration/SOFT_SCROLL_EDGE_BUILD_93.md`.
- Build 92 prevents cached Home and Library cards from reordering when their
  live refresh completes after a tab switch. Cached catalog rows now retain and
  use Komga `titleSort` or Kavita `sortName`, with a leading-article fallback
  for older cache payloads. Home persists the provider's last Continue Reading
  identity order per server and updates already-visible cards in place, so new
  provider entries append without shifting the rail. Focused coverage passed 33
  tests; the complete configured-iPhone suite passed 321 tests with zero
  failures and two credential-gated skips; fresh generic Release simulator
  analysis completed without diagnostics. A signed final-source Debug build
  kept the visible Home and Books ordering stable through repeated tab switches
  with no app runtime errors. The signed archive and separate local App Store
  export passed integrity, Apple Distribution app/widget signatures, production
  push/CloudKit/TestFlight/App Group entitlements, disabled debug entitlement,
  matching app/widget versions and dSYM UUIDs, raster icons, encryption
  declaration, and private-file checks. App Store Connect reported "Upload
  succeeded" at 11:29 EDT on 2026-10-03 and began processing version 1.1 build
  92. No reader was opened and no provider or tracker state changed. See
  `Integration/TAB_REFRESH_STABILITY_BUILD_92.md`.
- For tracker continuation, read `anilist updates/IMPLEMENTATION_PROGRESS.md`
  first: workstreams 01–05 are complete and 06 is final live validation.
- Build 91 packages the complete PR 3 reader, catalog-optimization, and tracker
  work through the guarded workstream-06 live harness. The exact committed tree
  passed 317 tests with zero failures and two credential-gated skips, fresh
  generic Release simulator analysis completed without diagnostics, and signed
  final-source Debug builds launched at populated iPhone Home and iPad Add
  Server without app/tracker runtime errors. The signed archive and separate
  local App Store export passed integrity, Apple Distribution app/widget
  signatures, production push/CloudKit/TestFlight/App Group entitlements,
  disabled debug entitlement, matching app/widget versions and dSYM UUIDs,
  raster icons, encryption declaration, and private-file checks. App Store
  Connect reported "Upload succeeded" at 10:02 EDT on 2026-10-03 and began
  processing version 1.1 build 91. No live workstream-06 tracker mutation was
  enabled. See `Integration/TRACKER_BUILD_91.md`.
- The unreleased `claude/1.1-features` working tree now implements tracker sync
  safety workstream 01 without changing build 90. Tracker credentials are behind
  an injected tracker-only store, AniList GraphQL and MAL updates require typed
  semantic acknowledgements, and link progress can be published only from a
  complete live provider snapshot after reading and reconciling the remote entry.
  Tracker-ahead or status-conflict links remain review-required and write nothing.
  Stable fingerprints coalesce per-link mutations, validated acknowledgements
  alone advance link state, permanent failures stop automatic retry, and legacy
  un-fingerprinted mutations wait for live reconstruction. The complete suite
  passed 260 tests with zero failures and one credential-gated skip; 26 focused
  tracker tests passed, generic Release simulator analysis was clean, and a signed
  local Debug build launched with populated Home rails and no app/tracker runtime
  errors. Nothing was uploaded. See `Integration/ANILIST_SYNC_SAFETY.md`.
- The same working tree now implements one-tap tracker OAuth workstream 02
  without changing build 90. Settings presents Connect/Connecting/Connected/
  Reconnect/Unavailable states, keeps custom client IDs under Advanced, verifies
  identity before storing credentials, persists expiry and account identity,
  preserves single-flight MAL refresh/rotation, and keeps links on disconnect
  unless they are separately removed. OAuth callbacks are service-bound,
  state-bound, expiring, single-use, and cancellation-safe. A Release preflight
  now blocks archives missing either public client ID without printing values.
  At initial implementation validation, the provider registrations/IDs did not
  yet exist in this checkout and were not created under that brief. The complete
  suite passed 274 tests with zero failures
  and one credential-gated skip; 19 focused OAuth/configuration tests passed and
  generic Release simulator analysis was clean with redacted fixture IDs. A signed
  local Debug build launched with populated Home rails and no tracker runtime
  errors; the host locked before interactive Settings inspection. Nothing was
  archived or uploaded. See `Integration/ANILIST_OAUTH_SETUP.md`.
- The same working tree now implements automatic Kavita library matching
  workstream 03 without changing build 90. A dedicated actor incrementally scans
  only active Kavita Manga libraries after connection/catalog triggers, uses
  deterministic explainable title and metadata scoring, persists per-service
  checkpoints and retry state, and cancels stale server or disconnected work.
  Only unambiguous identities proceed through workstream 01's complete-live-
  snapshot and remote-entry reconciliation gates; ambiguity, failures, and
  progress conflicts remain in a quiet Settings review queue and never interrupt
  reading. Rich AniList/MAL candidate metadata, explicit reversible ignore,
  manual search, site verification, and separate progress-conflict choices are
  included. The complete suite passed 290 tests with zero failures and one
  credential-gated skip; 19 focused matching/search tests passed and generic
  Release simulator analysis was clean with non-production fixture IDs. The
  production-source Debug app launched with populated Home rails and no
  app/tracker runtime error; populated review layouts were also checked on the
  configured iPhone and 13-inch iPad through a temporary in-memory fixture route
  that was removed before the final rebuild. Initial validation did not contact
  a real tracker. See `Integration/AUTOMATIC_TRACKER_MATCHING.md`.
- On 2026-10-01, workstreams 01–03 received live AniList and MyAnimeList
  validation with dedicated test accounts. The ignored
  `Config/Personal.xcconfig` now holds both public client IDs, and the configured
  iPhone simulator retains verified OAuth sessions in its Keychain for future
  local sessions; do not erase/reset that simulator, change the bundle ID, or
  disconnect the accounts without a test that requires it. Automatic matching
  exercised rate-limit pause/resume, live candidate metadata, manual identity
  selection, tracker-ahead and status-conflict no-write gates, explicit
  Keep-unlinked, and one acknowledged explicit AniList update. A cold relaunch
  retained both identities and scan/link state with zero sync problems. The final
  complete iPad suite passed 289 tests with zero failures and one credential-
  gated skip after the known offscreen WebKit test passed alone; a Release
  simulator build passed with the real local public IDs. The host data volume had
  less than 1 GiB free, so future XcodeBuildMCP sessions should set
  `derivedDataPath` to `/Volumes/Samsung 2TB/AI/XcodeDerivedData/Tsundoku` before
  building or testing. Build 90 is unchanged and nothing was archived or
  uploaded. See
  `Integration/TRACKER_WORKSTREAMS_01_03_LIVE_VALIDATION.md`.
- The same working tree now implements independent tracker chapter and volume
  mapping workstream 04 without changing build 90. Versioned explicit rules
  publish only the dimension they control, preserve deliberate two-dimensional
  custom mappings, and omit unknown fields from AniList and MAL requests.
  Conservative legacy migration requires a complete homogeneous live snapshot;
  mixed or empty catalogs retain their links, enter mapping review, and write
  nothing. Completion, explicit zero resets, total mismatches, typed statuses,
  acknowledgements, stable fingerprints, and coalesced per-link mutations all
  retain workstream 01's authoritative-snapshot and conflict gates. The final
  complete iPad suite passed 304 tests with zero failures and one credential-
  gated skip; all 71 focused tracker tests passed, a 20-run concurrency stress
  pass completed 20 of 20, and fresh generic Release simulator analysis was
  clean. Final-source Debug builds launched on the configured iPhone and iPad;
  chapter-only and volume-only live Kavita previews plus an Accessibility XXXL
  fixture layout were checked without saving or changing provider/tracker state.
  The temporary fixture route was removed and the iPad text size was restored.
  Real tracker payload readback remains reserved for workstream 06. Nothing was
  archived or uploaded. See
  `Integration/CHAPTER_VOLUME_PROGRESS_MAPPING.md`.
- The same working tree now implements tracker status, link management, and
  recovery UX workstream 05 without changing build 90. Connection UI is backed
  by verified health rather than token presence and distinguishes signed out,
  checking, connected identity/time, reconnect required, temporary outage, and
  rate limiting while preserving last-known identity, links, and queued work.
  Settings has compact account/count cards, filtered review routes, titled sync
  activity, redacted diagnostics, retry/reconnect actions, and precise discard
  confirmation. Series detail has accessible link-state badges, direct
  Link/Manage recovery, rule previews, and exact per-service unlink that sends
  no remote reset and preserves the other service and content progress. The
  final complete iPad suite passed 314 tests with zero failures and one
  credential-gated skip after the documented offscreen WebKit test passed alone
  and in the complete rerun; all 81 focused tracker tests passed and generic
  Release simulator analysis was clean. Connected, signed-out, offline, reconnect,
  pending/review, filtered navigation, and Accessibility XXXL layouts were
  checked across the configured iPhone and 13-inch iPad. Temporary Debug fixture
  routes were removed, text sizes were restored to Large, and final-source builds
  launched at populated iPhone Home and iPad Add Server. No provider checkpoint,
  OAuth session, link, or tracker entry changed. Real mutation/readback remains
  workstream 06. Nothing was archived or uploaded. See
  `Integration/TRACKER_STATUS_AND_RECOVERY_UX.md`.
- Workstream 06 now has a credential-gated, test-target-only live validation
  harness without a production route or backdoor. Separate read and mutation
  flags, an explicit approval marker, approved tracker/Kavita identities, an
  empty pending queue, atomic simulator-local baselines, redacted structured
  logs, bounded timeouts, independent cleanup, real readback, omitted-dimension
  checks, and field-level restoration verification are enforced. The focused
  tracker suite passed twice with 84 tests, zero failures, and one expected
  live skip;
  the complete configured-iPad suite passed 317 tests with zero failures and
  two credential-gated skips, and fresh Release simulator analysis was clean.
  A signed final-source Debug build launched on both preserved simulators; the
  iPhone retained both verified accounts with zero pending updates and was
  returned to Home, while the iPad remained at Add Server.
  No live tracker request or mutation was enabled because Ram has not yet named
  and approved the sacrificial AniList/MAL entries and corresponding Kavita
  series/book targets. Build 90 is unchanged and nothing was archived or
  uploaded. See `Integration/TRACKER_WORKSTREAM_06_LIVE_VALIDATION.md`.
- Build 90 reduces Home's Kavita request fan-out by using the provider's batch
  series endpoint for pinned and Continue Reading rails, narrows cached-series
  reads and updates to the selected library or requested identities, and makes
  EPUB download byte accounting constant-time per completed file with exact
  reconciliation at resume and completion. Batch catalog refreshes retain rich
  cached metadata and multi-book counts while applying fresh provider progress.
  The complete suite passed 245 tests
  with zero failures and one credential-gated skip; focused optimization tests
  passed 81. The configured iPhone simulator launched with populated Home rails
  and no runtime errors, and generic Release simulator analysis completed
  without diagnostics. The signed archive and local App Store export passed
  integrity, production entitlements, app/widget signatures and versions, dSYM
  matching, raster icons, encryption, and private-file checks. App Store Connect
  reported "Upload succeeded" at 09:56 EDT on 2026-09-30 and began processing
  build 90. See `Integration/OPTIMIZATION_BUILD_90.md`.
- Build 89 centers a page selected from the image-reader grid in vertical
  scrolling, including when that page already crosses the reading line. Slider
  jumps and initial resume positioning keep their prior alignment, and paged
  modes are unchanged. The complete suite passed 243 tests with zero failures
  and one credential-gated skip, including iPhone and iPad sized UIKit layout
  checks. Generic Release simulator analysis completed without diagnostics.
  The signed archive and local App Store export passed integrity, production
  entitlements, app/widget signatures and versions, dSYM matching, raster
  icons, encryption, and private-file checks. App Store Connect reported
  "Upload succeeded" at 09:53 EDT on 2026-09-28 and began processing build 89.
  See `Integration/GRID_CENTER_BUILD_89.md`.
- Build 88 fixes a partial bulk Mark read/unread failure leaving acknowledged
  books with stale local resume checkpoints and discarding untouched books'
  pending progress. It also makes image-reader grid jumps align a page that is
  only partly visible in vertical mode. The complete suite passed 242 tests
  with zero failures and one credential-gated skip; focused tests passed 50.
  Generic Release simulator analysis completed without diagnostics. The signed
  archive and local App Store export passed integrity, production entitlements,
  app/widget signature, version, dSYM, icon, encryption, and private-file
  checks. App Store Connect reported "Upload succeeded" at 09:23 EDT on
  2026-09-28 and began processing build 88. See
  `Integration/REVIEW_FIX_BUILD_88.md`.
- Build 87 (version 1.1) adds page-thumbnail navigation with a slider scrub
  preview, opt-in Live Text on image pages, Kavita-only Want to Read (series
  star and Home rail), series multi-select with bulk Mark read/unread/Download
  and Mark previous as read, a Lock Screen Continue Reading widget, and a
  Control Center Continue Reading control. It also fixes a stuck scrub state
  caused by iOS 26 Slider editing callbacks. App Store Connect accepted build
  87 ("Upload succeeded", 01:39 EDT 2026-09-28) and began processing it. See
  `Integration/FEATURES_BUILD_87.md` for behavior, validation, and the
  XCUITest harness used for live simulator checks.
- Build 86 is a source-identical re-upload of build 85 for external TestFlight
  testing. Builds 77, 84, and 85 were exported with
  `testFlightInternalTestingOnly`, which permanently prevents App Store Connect
  from offering them to external groups. Build 86 used the checked-in
  `Build/ExportOptions.plist` without that key; App Store Connect reported
  "Upload succeeded" at 18:49 EDT on 2026-09-25; after processing it was added
  to the external `dokusha` group (5 testers) with What to Test notes and
  reached TestFlight status "Testing" immediately. On 2026-09-26, build 86 was
  resubmitted to App Review for public App Store release of version 1.0
  (status "Waiting for Review", automatic release after approval), replacing
  rejected build 52. China mainland was removed from availability (174 regions)
  because book apps there need an NPPA permit. The review notes walk reviewers
  through adding the demo Kavita server with a non-admin, non-expiring Auth Key
  kept only in App Store Connect's sign-in field. Content Rights intentionally
  remains "does not contain third-party content" at Ram's direction. On 2026-09-25,
  `codex/progress-conflict-preview` was fast-forwarded into Forgejo `main` at
  `24db894` on Ram's instruction, and Ram approved external TestFlight testing.
- Build 85 presents a two-column manga progress comparison before installing
  the interactive reader whenever Tsundoku's device-local checkpoint differs
  from live Kavita/Komga progress or, offline, the downloaded copy's checkpoint.
  Each labeled card renders its exact page. Tapping a card opens an unrestricted
  read-only preview with Back navigation; preview browsing never records history,
  statistics, or progress. Explicit `Use Page` actions either discard the stale
  local mutation in favor of the provider or durably force the selected local
  page through timestamp conflict arbitration. Build 85 carries build 84's
  offline-resume and catalog-refresh fixes forward. See
  `Integration/PROGRESS_CONFLICT_BUILD_85.md`.
- Build 85 validation: 223 tests passed, zero failed, and one credential-gated
  skip in the complete suite; the separately enabled live Kavita integration
  test passed and restored its original checkpoint. Generic Release simulator
  analysis completed without diagnostics. Live iPhone checks exercised both
  chooser cards, exact-page previews, unrestricted preview navigation, Back,
  safe-area placement, and closing without a save; the temporary Debug-only
  mismatch route was removed. The final production-source build launched on the
  configured iPhone and on the onboarding-only 13-inch iPad simulator. The
  signed archive and local App Store export passed integrity, Apple Distribution
  app/widget signatures, production entitlements, build/dSYM matching, icons,
  encryption, and private-file checks. App Store Connect accepted internal-only
  build 85 and reported "Upload succeeded" at 20:37 EDT on 2026-09-24. The
  package is processing for TestFlight.
- Build 84 branches from main at `5115530` and fixes download-time image resume,
  obsolete downloaded-page reuse after content changes, loss of acknowledged
  EPUB XPath checkpoints offline, and Collections/Readlists refresh. A new
  device-local `ResumeCheckpointRecord` survives queue acknowledgement; live
  provider progress remains authoritative. Image packages gain a revision sidecar
  migrated from their download records, and local-package lookups fall back
  after two seconds. See `Integration/OFFLINE_READER_FIX_BUILD_84.md`.
- Build 84 final suite: 214 passed, zero failed, one credential-gated skip.
  The documented offscreen WebKit test failed in an earlier run, then passed
  alone and in the final suite without a code change. Release analysis is clean.
  The signed iPhone launched with existing setup and exercised catalog refresh
  and manga resume; the signed iPad launched at onboarding. The final live Kavita
  integration test passed with its original checkpoint restored. The signed
  archive and local App Store export passed integrity, signature, entitlement,
  build/dSYM, icon, encryption, and private-file checks. App Store Connect
  accepted internal-only build 84 and reported "Upload succeeded" at 07:34 EDT
  on 2026-09-23. The package is processing for TestFlight.
- On 2026-09-19, `review/app-quality-build-79` was fast-forwarded into Forgejo
  `main` at `a5dafdc` on Ram's instruction. `nav-bar-test` was then created from
  that updated main. Build 83 keeps build 82's native iPhone-style bottom tab
  bar on iPad, fixed rather than minimizing or adapting into a top tab bar or
  leading sidebar. It restores Library's Series, Collections, and Readlists
  segmented picker to the top navigation bar, using the same implementation as
  iPhone. Search remains separate. See `Integration/NAV_BAR_TEST_BUILD_83.md`
  for details.
- Build 83 validation: 208 tests passed, zero failed, and one credential-gated
  live test skipped; all 3 focused navigation tests passed. Generic Release
  simulator analysis completed without diagnostics. Live iPadOS 26.5 checks on
  the 13-inch iPad simulator confirmed the centered top picker, all three
  Library scopes, the fixed bottom app tab bar, and removal of the picker outside
  Library. The temporary Debug-only route used for the check was removed, and
  the final production-source build launched at onboarding. The signed archive
  and local App Store export passed IPA integrity, Apple Distribution app/widget
  signatures, production entitlements, build and dSYM matching, icons,
  encryption, and private-file checks. App Store Connect accepted internal-only
  build 83 and reported "Upload succeeded" at 11:45 EDT on 2026-09-19; the
  package is processing for TestFlight. The branch is pushed to Forgejo and
  remains separate from `main` for testing.
- After the build 83 upload, `nav-bar-test` received a behavior-neutral source
  cleanup before review: the obsolete custom-dock theme token, redundant
  adaptive-shell wrapper, destination metadata formerly used for custom button
  ordering, and old dock/preferences test names were removed. The 3 focused
  navigation tests and the complete 208-test suite still pass with zero
  failures and the same credential-gated skip. This cleanup retains build number
  83 and was not uploaded as a separate TestFlight package.
- Build 82 introduced the fixed native iPad bottom tab bar and initially placed
  the Library picker in a bottom accessory. Build 83 supersedes that picker
  placement because SwiftUI's native tab-view bottom accessory begins on iOS
  26.1 rather than the app's full iOS 26.0 deployment range, and it belongs to
  the root tab view rather than Library's navigation bar.
- Build 82 validation: 208 tests passed, zero failed, and one credential-gated
  live test skipped; all 3 focused navigation tests passed. Generic Release
  simulator analysis completed without diagnostics. Live iPadOS 26.5 checks on
  the 13-inch iPad simulator confirmed the fixed bottom bar, all three Library
  scopes, accessory removal outside Library, and persistence of the bar after a
  deep Settings scroll. The final production-only build launched at onboarding.
  The signed archive and local App Store export passed IPA integrity, Apple
  Distribution app/widget signatures, production entitlements, build and dSYM
  matching, icons, encryption, and private-file checks. App Store Connect
  accepted internal-only build 82 and reported "Upload succeeded" at 11:26 EDT
  on 2026-09-19; the package is processing for TestFlight. The branch is pushed
  to Forgejo and remains separate from `main` for testing.
- Build 81 continued the then-unmerged `review/app-quality-build-79` branch. It
  fixes an in-progress vertical manga opening with an initially visible page
  permanently stuck at `Loading page… 0%`. The page transfer delegate now owns
  one eagerly constructed URLSession, preventing concurrent first requests from
  creating separate task-identifier namespaces and overwriting one another's
  continuations. Cancellation before a URLSession task starts also completes its
  continuation directly. See `Integration/READER_FIX_BUILD_81.md` for details.
- Build 81 validation: 209 tests passed, zero failed, and one credential-gated
  live test skipped; 11 focused reader-transfer tests passed. One documented
  offscreen WebKit test failed in an initial complete run, then passed alone and
  in the subsequent complete run without a code change. Release simulator
  analysis was clean. A cold-cache iPhone check reproduced and then fixed We
  Never Learn Volume 11 at Page 166 of 197; the restored page and its neighbor
  rendered without scrolling, continuation warnings disappeared, and provider
  progress remained unchanged. The 13-inch iPad build launched at onboarding.
  The signed archive and local App Store export passed integrity, signature,
  entitlement, build, dSYM, icon, encryption, and private-file checks. App Store
  Connect accepted build 81 and reported "Upload succeeded" at 10:13 EDT on
  2026-09-17; the package is processing for TestFlight. This branch was merged
  into `main` by fast-forward on 2026-09-19.
- Build 80 continued the then-unmerged `review/app-quality-build-79` branch.
  It reduces Kavita detail-screen requests from five to three, reuses UTC date
  parsers, and limits recent-history book-cache reads/decodes to the selected
  20 book identities. Progress remains freshly fetched and no storage migration
  is introduced. See `Integration/OPTIMIZATION_BUILD_80.md` for details.
- Build 80 validation: 207 tests passed, zero failed, one credential-gated skip;
  45 focused tests passed. Release simulator analysis was clean. Signed iPhone
  checks verified 99-volume ordering, stable Continue Reading, EPUB metadata,
  and Home covers without opening a reader or changing provider progress. The
  iPad launches but still lacks server setup. The local App Store export passes
  signature, entitlement, IPA integrity, symbols, icon and private-file checks.
  App Store Connect accepted build 80 on 2026-09-16 and reported "Upload
  succeeded" at 20:11 EDT. The package is processing for TestFlight; installation
  availability remains pending Apple. This branch was later merged into `main`
  through build 81 on 2026-09-19.
- Build 79 is an application-review build on `review/app-quality-build-79`,
  branched from Forgejo `main` at `a5e0b3d` and merged through build 81 on Ram's
  instruction on 2026-09-19. It fixes truncated series/collection/readlist
  catalogs, HTTP error bodies saved as downloads, paused/stale download
  callbacks, and stale tracker-search results. It shares decoded/offline covers,
  avoids repeated sorting and whole-library tracker-preview scans, honors reader
  memory purges, and improves accessibility headers and book/readlist
  presentation. See `Integration/REVIEW_BUILD_79.md` for scope and validation
  details.
- Build 79 validation: 202 tests passed, zero failed, and one credential-gated
  live test skipped on Xcode 27.0 (27A266a), iOS 26.5 iPhone 17 Pro. Release
  simulator analysis completed without diagnostics. Live iPhone series/header,
  metadata, cover and library checks passed, including the largest accessibility
  text size (restored to Large). No pages were turned or provider progress
  changed. The 13-inch iPad built and launched but still lacks server setup.
  Build 79 is signed and archived. Its App Store export passes IPA integrity,
  Apple Distribution app/widget signatures, matching build/dSYM UUID checks,
  production push/CloudKit, TestFlight and App Group entitlements, disabled debug
  entitlement, encryption declaration, private-file and raster-icon checks.
  App Store Connect accepted build 79 on 2026-09-16 and reported "Upload
  succeeded" at 15:16 EDT. The uploaded package is processing; TestFlight
  installation availability is pending Apple.
- Build 78 extends the EPUB live-preview panel through the bottom safe-area
  region, adds a confirmation-gated reset to the complete app-default EPUB
  configuration without deleting presets, removes Screentone's hard shadow
  from progress-save toasts, and replaces Screentone's dotted progress fill
  with diagonal stripes.
- Build 78 validation: the complete suite passed 189 tests with zero failures
  and one credential-gated skip; the focused 51-test EPUB/settings suite also
  passed. New coverage locks the full reset target and the Screentone stripe and
  shadow policies. Live iPhone 17 Pro checks confirmed the preview panel paints
  through the physical bottom edge, the reset control presents its confirmation,
  and progress bars use diagonal stripes. The confirmation was cancelled, the
  theme was restored to Default/System, no pages were turned, and the existing
  Kavita checkpoint remained unchanged. The 13-inch iPad simulator built and
  launched successfully but still lacks a configured server for a live EPUB
  panel check. Generic Release simulator analysis completed without diagnostics.
  Build 78 is archived and signed; its separate App Store export passes IPA
  integrity, app/widget Apple Distribution signatures, matching build numbers
  and dSYM UUIDs, production push and CloudKit entitlements, TestFlight and App
  Group entitlements, disabled debug entitlement, encryption declaration,
  private-file checks, and raster-icon checks. App Store Connect accepted build
  78 on 2026-09-16 and reported "Upload succeeded" at 07:25 EDT. The uploaded
  package is processing; TestFlight installation availability is pending Apple.
- Build 77 adds four selectable app appearances: the unchanged Default plus
  Screentone, Spectrum, and Kissa. Each theme supplies light and dark palettes,
  semantic surfaces, cover geometry and shadows, display typography, badges,
  progress treatments, and navigation accents while preserving the native
  iPhone tab bar and configurable iPad dock. Spectrum varies its accent by
  destination and content type; Screentone uses hard registration shadows and
  halftone loading/progress fills; Kissa uses warm paper surfaces, matcha
  accents, serif display headings, and subtle grain. Manga/EPUB page content
  remains neutral and reader chrome remains opaque near-black. Settings now
  includes a live theme picker plus System, Light, and Dark appearance choices.
  The selection is immediately durable locally and mirrors through the existing
  CloudKit-backed preference store for cross-device restoration.
- Build 77 validation: the complete suite passed 187 tests with zero failures
  and one credential-gated skip. New coverage verifies backward-compatible
  decoding, local relaunch durability, and cross-device appearance mirroring.
  Live iPhone 17 Pro checks exercised every theme plus the light/dark controls
  across Home, Library, Downloads, and Settings; Screentone's black unread
  badges, Spectrum's destination/content accents, and Kissa's warm dark palette
  all rendered as intended. The simulator and synchronized preference were
  restored to Default and System afterward, and no reader pages were opened or
  turned. The 13-inch iPad simulator built and launched successfully but still
  has no configured server, so live custom-dock validation remains outstanding.
  Generic Release simulator analysis completed without diagnostics. Build 77
  is archived and signed; its separate App Store export passes IPA integrity,
  app/widget Apple Distribution signatures, matching build numbers and dSYM
  UUIDs, production push and CloudKit entitlements, TestFlight and App Group
  entitlements, disabled debug entitlement, encryption declaration,
  private-file checks, and raster-icon checks. App Store Connect accepted build
  77 on 2026-09-15 and reported "Upload succeeded" at 19:43 EDT. The uploaded
  package is processing; TestFlight installation availability is pending Apple.
- Build 76 makes both image and EPUB reading surfaces truly full screen while
  keeping their dark reader chrome inside the device safe areas. The UIKit
  collection view and EPUB WebView opt out of automatic content-inset adjustment,
  removing the home-indicator-height empty strip from vertical EPUBs. EPUB
  settings now begin with a one-tap named-preset list; users can save all current
  layout, theme, font, typography, paragraph, margin, and spacing options,
  replace or delete presets, and reapply one without leaving the live preview.
  Current EPUB preferences and presets share a timestamped, versioned settings
  snapshot in the existing CloudKit-backed preference store. Build-75 local
  preferences migrate automatically, local changes remain immediately durable,
  and foreground reconciliation imports newer settings on another device.
- Build 76 validation: the complete suite passed 184 tests with zero failures
  and one credential-gated skip; all 38 EPUB tests and all 9 reader-preference
  tests passed. New coverage verifies complete preset capture, normalized
  duplicate-name replacement, preferences-only migration, and preset creation
  and deletion across two simulated devices with independent local stores.
  Live iPhone 17 Pro checks confirmed EPUB text and manga pages render through
  the bottom system-safe-area region while reader chrome stays safely inset.
  A temporary Vertical Night preset was saved, displayed, selected, and deleted;
  no pages were turned and the reader was closed at its original checkpoint.
  The 13-inch iPad simulator built and launched successfully but still has no
  configured server, so live iPad reader validation remains outstanding; the
  existing 1024-by-1366 EPUB WebKit coverage passed. Generic Release simulator
  analysis completed without diagnostics. Build 76 is archived, signed, and its
  local App Store export passes IPA integrity, app/widget Apple Distribution
  signatures, matching build numbers and dSYM UUIDs, production push/CloudKit,
  TestFlight and App Group entitlements, disabled debug entitlement, encryption
  declaration, private-file checks, and raster-icon checks. App Store Connect
  accepted build 76 on 2026-09-15 and reported "Upload succeeded" at 14:50 EDT.
  The uploaded package is processing; TestFlight installation availability is
  pending Apple.
- Build 75 adds a live EPUB settings panel over the lower 55 percent of the
  reader, leaving the current book visible above its scrollable controls. The
  reader viewport stays fixed, reading gestures are disabled during editing,
  and one captured locator anchors typography changes for the editing session.
  Explicit font, text size, line height, and spacing rules now override publisher
  paragraph styles; Book Default retains publisher font selection and inline
  emphasis remains intact. Series details include a persistent ascending or
  descending toggle and a separate Continue Reading row for the latest incomplete
  provider checkpoint, with deterministic fallback when timestamps are absent.
- Build 75 live iPhone checks confirmed System Sans and a 24-point size render
  in the visible book preview; Book Default and 18 points were restored afterward.
  The EPUB remained in Section 14. One Piece - Digital Colored Comics reversed
  between Volumes 1 and 99 while Continue Reading remained on Volume 2, and its
  resume action opened Page 2 of 209. No manga pages were turned. A fresh 13-inch
  iPad simulator launched successfully but had no configured server, so live
  iPad reader validation remains outstanding. Build 75 is archived and its local
  App Store export passes IPA integrity, app/widget Apple Distribution signatures,
  matching build numbers and dSYM UUIDs, production push/CloudKit, TestFlight and
  App Group entitlements, disabled debug entitlement, encryption declaration, and
  private-file and raster-icon checks. The final suite passed 181 tests with
  zero failures and one credential-gated skip. App Store Connect accepted build
  75 on 2026-09-15 and reported "Upload succeeded" at 14:20 EDT. The uploaded
  package is processing; TestFlight installation availability is pending Apple.
- Build 74 expands EPUB reading controls and gives paged navigation a restrained
  physical-page cue without a curl animation. Successful in-section page turns
  now briefly reveal a theme-aware directional edge highlight and depth shadow
  over the existing exact-column slide; Reduce Motion shortens the cue. The
  reader adds Athelas, Charter, Iowan Old Style, Baskerville, New York, and
  System Sans alongside the publisher default, with persistent font size, line
  height, and margin sliders. Text alignment supports book default, left, and
  justified; paragraph starts support book default, margin, and indentation.
  Character and word spacing live in a collapsed Advanced section. Older saved
  EPUB preferences decode with compatible defaults instead of resetting, and
  offscreen WebViews now force layout before as well as after restoration so a
  typography reload cannot apply its saved position before the scroll extent
  exists. PDF extraction remains available because it does not conflict with
  these changes.
- Build 74 validation: the complete suite passed 179 tests, failed zero, and
  skipped one credential-gated live test; all 37 EPUB tests passed. Coverage
  verifies old-preference migration, full preference persistence, reading-font
  availability on iOS 26.5, generated typography CSS, the directional page cue,
  and offscreen restoration ordering. Live iPhone 17 Pro checks opened the
  full-height settings sheet, expanded Advanced, applied Athelas, and recorded
  paged turns through Section 14. The original Book Default, Vertical Scroll,
  Section 14 Page 3 state was restored and the reader closed with Page 14 in
  recent history. A fresh 13-inch iPad simulator launched the build, but lacked
  a content-server setup for a live reader pass. Generic Release simulator
  analysis completed without diagnostics. Build 74 is signed and archived; the
  uploaded App Store package passed IPA integrity, Apple Distribution app/widget
  signatures, matching dSYM UUIDs/build numbers, raster icon, production push
  and CloudKit entitlements, TestFlight entitlement, App Group, disabled debug
  entitlement, encryption declaration, and private-file checks. App Store
  Connect accepted build 74 on 2026-09-11 and reported “Upload succeeded” with
  the package processing. TestFlight installation is pending Apple processing.
- Build 73 reduces EPUB section loading during quick sequential navigation.
  Each activation immediately starts a bounded window: two rendered sections in
  each direction and prepared HTML three sections out, nearest first. Handoffs
  preserve other staged WebViews rather than throwing the window away. Scroll
  callbacks no longer reschedule prefetch work. A reader-session resource cache
  coalesces shared font/image/style transfers and reuses bytes across sections;
  its keys include server/book identity, content revision, and URL, and its
  LRU budget is 48 MiB / 128 entries. Failures remain retryable and memory warnings
  clear speculative views and cached resources. The fixed 350-ms post-load wait
  is replaced with font readiness, synchronous restoration, and forced layout.
  It deliberately does not await animation frames, which can be suspended in
  offscreen WebViews. The section-load watchdog now follows each load sequence.
- Build 73 validation: the complete suite passed 174 tests, failed zero, and
  skipped one credential-gated live test; all 33 EPUB tests passed. Added coverage
  checks eager/bounded prefetch windows, concurrent resource coalescing,
  server/book/revision isolation, byte-budget eviction, memory purge, failed-load
  retry, and offscreen layout readiness with a 1024-by-1366 viewport. Live iPhone
  simulator pulls moved from Section 14 through 15, the single-page illustrated
  Section 16, and the 23-page Section 17 without a visible Loading section pill,
  then returned through the same sections. Video confirmed already-rendered
  directional slides. The reader closed at the original Section 14 Page 3;
  its toast confirmed "Progress saved to Kavita, Page 14." Physical-device
  performance remains for TestFlight validation. Generic Release simulator
  analysis completed without diagnostics. Build 73 is signed and archived; its
  separate App Store export passed IPA integrity, Apple Distribution app/widget
  signatures, matching dSYM UUIDs/build numbers, raster icons, production push
  and CloudKit entitlements, TestFlight entitlement, App Group, disabled debug
  entitlement, encryption declaration, and private-file checks. App Store Connect
  accepted build 73 on 2026-09-11 and reported "Upload succeeded" with the
  package processing. TestFlight installation is pending Apple processing.
- Build 72 fixes vertical EPUB section lockups caused by a boundary latch that
  survived for the entire lifetime of a cached WebView. Boundary intent now
  belongs to one drag and is consumed only on release; cancelled/retracted pulls
  reset it, short sections always permit vertical bounce, and a deliberate
  outward release at an edge also handles missing final scroll-offset samples.
  The centered Section transition card is removed. Directional handoffs use an
  opaque 0.34-second eased slide with no text cross-fade or forced bounce snap;
  Reduce Motion retains its short dissolve. The redundant cross-layer gesture
  release latch and notice-dismissal task are gone. Document preparation and
  offline reads run off the main actor, and prefetch task tokens prevent an
  older cancelled task from deleting a newer retry's handle. A 20-second stalled
  section-load recovery clears pending presentation state and lets the user
  keep reading and retry without reopening the reader.
- Build 72 validation: 170 tests passed, zero failed, and one credential-gated
  live test skipped on stable Xcode 26.6 / iOS 26.5 iPhone 17 Pro. All 29 EPUB
  tests passed, including 100 repeated forward/reverse gesture cycles,
  cancellation/retraction, short sections, quick edge releases, and existing
  WebKit rendering tests. Generic Release simulator static analysis completed
  with no diagnostics. Live iPhone simulator checks repeatedly moved Sword Art
  Online 19: Moon Cradle between Section 14 Page 3 and Section 15 Page 1,
  including quick 0.3-second pulls. Frame inspection confirmed the directional
  slide without the center card or text cross-fade. The reader was returned to
  Section 14 Page 3 (32 percent) and explicitly closed after testing. iPad UI
  and physical-device performance were not rerun in this validation.
  Build 72 is signed and archived locally. Its separate App Store export passed
  IPA integrity, Apple Distribution signature, app/widget build and dSYM UUID,
  raster icon, production push/CloudKit, TestFlight entitlement, App Group,
  disabled debug entitlement, encryption declaration, and private-file checks.
  App Store Connect accepted the upload on 2026-09-11 and reported
  "Upload succeeded" with the package processing. Build 72 is uploaded, but
  TestFlight installation availability remains pending Apple processing.
- Build 71 makes EPUB section handoffs fast, smooth, and unmistakable without
  changing the deliberate vertical-overscroll gesture added in build 68. Near
  either section edge, the reader now fetches and fully renders the adjacent
  Section in an offscreen WebView. Releasing a boundary pull immediately glides
  that ready Section over the current one in the reading direction; the Section
  just left is retained for an equally immediate reverse pull. A short dark
  reader-chrome card and light haptic identify the next or previous Section and
  its position in the book. The outgoing page remains visible whenever an
  uncached destination genuinely needs time, and Reduce Motion uses a dissolve.
  Initial saved-preference restoration also no longer races authenticated-client
  setup and presents a transient reader error after an app update.
- Build 68 makes vertical-scroll EPUB sections continuous. A deliberate
  36-point rubber-band pull past the bottom loads the next Section, while the
  equivalent pull past the top loads the previous Section; the request is
  latched so one gesture cannot skip multiple sections. Vertical rendered-page
  math now identifies the final partial viewport as the last page, fixing the
  misleading `Page 2 of 3` label at the true section bottom. Scrolling-mode
  taps remain chrome-only and never move reading position.
- Build 67 keeps both image and EPUB readers open across app switching and
  background process eviction. Reader presentation is now owned at the app
  root instead of by transient catalog/detail views, and the active book plus
  its reader context is stored durably until the reader's explicit Close action.
  Cold restoration waits for the matching authenticated client (or uses a
  complete offline package), and adjacent chapter/volume transitions update the
  saved restoration book without replacing the live full-screen cover.
- Build 66 fixes Continue Reading widget links that could fail to open a Kavita
  EPUB after Tsundoku was fully terminated. Cold launch restores the selected
  server profile before its authenticated client is ready; system navigation
  now activates the requested profile whenever the matching client is absent
  and retries when concurrent setup reconciliation supersedes that activation.
  Warm widget launches and manga routes retain their existing behavior.
- Build 66 also publishes the post-build-65 code review. It rejects content
  operations when a retained navigation item belongs to another server,
  prevents superseded Home,
  Library, Search, collection, readlist, and series-detail loads from replacing
  current state, batches SwiftData catalog upserts, and coalesces reader-driven
  widget, Spotlight, App Shortcut, and synchronizable Keychain work. Poster
  downloads now throttle widget reloads, EPUB resources that differ only by a
  stripped credential no longer create duplicate-key crashes, and pending
  cross-device mirrors flush when the app backgrounds.
- Build 65 fixes EPUB progress that appeared to sync successfully but resumed
  at the locator from the start of the prior reading session. Kavita represents
  an EPUB checkpoint with both a section number and an XPath inside that
  section; progress conflict resolution now writes a newer XPath even when the
  section number is unchanged. First-section progress uses a marked but valid
  Kavita XPath with a nonzero sentinel, then decodes back to section one; if
  Kavita later resets the raw page to zero for Mark Unread, the retained marker
  is ignored. Identical EPUB checkpoints and same-page image checkpoints remain
  no-ops.
- Build 64 attempted to distinguish first-section EPUB progress from unread
  state using a raw-zero XPath alone, but Kavita can retain that XPath during
  Mark Unread. It was uploaded on 2026-08-24 and is superseded by build 65.
- Build 63 contained the same-section conflict-resolution fix but still dropped
  a saved XPath in an EPUB's first section. It was uploaded on 2026-08-24 and is
  superseded by build 65.
- Build 62 restores useful Continue Reading widgets across every iOS 26 Home
  Screen appearance. Book covers and the play control now opt into full-color
  accented rendering so Clear and Tinted modes cannot flatten them into blank
  opaque shapes, both widget configurations declare a concrete removable
  background, and the no-resume state uses a simple archive-safe layout whose
  tap asks the app to republish its snapshot. It carries forward build 60's
  placeholder validation, fast missing-snapshot retry, foreground timeline
  reload, stale server-profile recovery, and exact-book deep-link protection.
- Build 61 makes in-reader chapter/volume boundaries behave as a continuous
  content stream instead of performing a fresh resume. Moving forward now
  enters the next book on its first page, moving backward enters the previous
  book on its final page, and speculative image preparation targets that same
  boundary page. Normal opens from Home, Library, widgets, and the other app
  surfaces continue to honor live, pending, and local-history resume progress.
- Build 60 fixes a Continue Reading widget that could remain on WidgetKit's
  redacted preview and then open the preview's fake `preview` series identity.
  Placeholder entries now use a dedicated safe refresh link rather than a read
  link, malformed shared items and pending routes are discarded, missing shared
  snapshots retry after one minute, and every app foreground republishes the
  current snapshot and requests fresh widget timelines. A stale real route also
  recovers after a server profile UUID changes when its cached series has a
  unique configured match or only one server profile is configured. Mirrored
  preferred-book lookup is now scoped to that resolved server so equal remote
  IDs on different providers cannot cross-contaminate a resume.
- Build 59 makes manga chapter/volume handoffs feel continuous in both
  directions. The incoming reader glides over the outgoing page in the active
  LTR, RTL, or vertical reading direction, with a Reduce Motion dissolve. A
  short opaque reader-chrome card identifies the destination as the next or
  previous Chapter/Volume and shows its title. Loading chrome is delayed so a
  prepared transition does not flash a spinner. Both boundary directions are
  speculatively prepared near their corresponding edge, and the just-departed
  book is retained as the reverse destination so immediate back-and-forth
  navigation does not repeat adjacency or manifest requests. The build carries
  forward build 58's outgoing-checkpoint flush and incoming-callback gating.
- Build 58 makes Fit the default wide-page policy for new manga-reader
  preferences while preserving every explicitly saved Fit or Split choice.
  Paged LTR, paged RTL, and vertical continuous readers now continue into the
  adjacent chapter or volume when the user pushes past the reading boundary.
  The incoming manifest and restored display unit are prepared near the end of
  the outgoing book, which remains visible if a live request still needs time.
  The outgoing checkpoint is persisted and synced immediately but silently;
  the incoming server checkpoint is restored without being treated as a settled
  reading event. Late UIKit callbacks from the outgoing book are rejected after
  the book identity changes so they cannot overwrite incoming progress.
- Build 57 addresses the remaining fast-scroll hitch on already-cached large
  color pages. Page bitmaps are now fully prepared off the main thread, and
  concurrent visible/prefetch requests share one decode. Vertical mode decodes
  and retains three pages behind and ten ahead instead of decoding only the
  nearest two; its decoded-image cache is 256 MB / 24 images and its compressed
  data cache is 192 MB, with both remaining purgeable under iOS memory pressure.
  Original cached and downloaded image bytes remain untouched. Live Kavita
  testing used cached One Piece - Digital Colored Comics Volume 1 pages on an
  iOS 26.5 iPhone 17 Pro simulator. The reader rendered the full-resolution
  color artwork after repeated rapid navigation, and Kavita progress was
  restored from the test's displayed Page 18 to its original raw page 16 /
  displayed Page 17.
- Build 56 fixes vertical-reader stalls on large color manga. Preload windows
  now finish their bounded work instead of cancelling and restarting slow page
  transfers every time the vertical reading line crosses a page; the newest
  position is retained for the next window. Visible download progress is
  coalesced into meaningful five-percent steps so large pages cannot flood the
  main actor with hundreds of tiny animated updates. Live Kavita testing used
  One Piece - Digital Colored Comics Volume 1 (745 MB / 219 pages): sampled
  color pages were roughly 2.9-3.8 MB and took 1.1-2.6 seconds to fetch, versus
  roughly 0.95-1.98 MB and 0.36-0.83 seconds for black-and-white One Piece.
  Rapid vertical scrolling reached displayed Page 9 with the destination image
  already present. The live checkpoint was restored from raw page 8 to its
  original raw page 4 / displayed Page 5 after testing.
- Build 55 moves Continue Reading play controls to the bottom-right of covers
  while unread-count badges remain at the top-right. Kavita series details now
  offer Mark series read and Mark series unread in the three-dot menu through
  Kavita's bulk series endpoints; successful actions clear only that series'
  local resume artifacts. Home now reconciles zero-progress provider state
  against old local and cross-device activity, with a five-minute checkpoint
  grace period and durable pending-progress protection. Live Kavita validation
  confirmed Assassination Classroom has 0 of 27 books read and no provider
  progress; its erroneous Continue Reading entry came from stale local activity.
- Build 54 adds a widget-style play control to each Home Continue Reading
  cover. The 44-point accent circle sits inside an independent 52-point touch
  target and opens the last active book directly; the surrounding cover remains
  a separate link to series details. Local/cross-device book activity selects
  the exact volume when available, while provider-only activity retains the
  existing most-recent in-progress fallback.
- Build 53 prevents late asynchronous page-progress callbacks from replacing a
  decoded manga page with a permanent Loading page placeholder. A finished
  image or failure is now terminal for that page view. Live Kavita validation
  reproduced the issue on We Never Learn Volume 10 at restored Page 7: the
  server returned the page successfully, a valid 1500-by-2250 PNG was present
  in the app cache, and the stale presentation callback hid it. The fixed build
  displayed the same restored page immediately, and live progress was restored
  to Kavita raw page 6 / displayed Page 7 after testing. Build 53 also clarifies
  the empty iCloud setup message by stating that no other-device data was found
  and asking the user to verify both iCloud sign-in and iCloud Keychain.
  Build 52 fixes the App Review clean-install onboarding rejection from build
  45. The Add Server screen previously rendered its iCloud setup-recovery
  spinner unconditionally, treated an available iCloud account as still
  checking, and kept the setup state at checking forever when no synchronized
  server existed. A completed empty check now has an explicit No Setup Found
  state, no-account and unavailable states render without a spinner, and
  delayed CloudKit/Keychain imports continue polling silently in the
  background. Build 51 is a clean stable-Xcode rebuild of build 50 with no
  product-code changes after build 50's TestFlight record validated but did not become
  eligible for its automatic internal-group assignments. Build 50 is itself a
  stable-Xcode rebuild of build 49. App Store Connect likewise validated build
  51 but did not create its TestFlight testing state: its status and group
  controls remain blank/disabled. This reproduces Apple's known TestFlight
  backend-processing failure rather than a signing or package defect. Do not
  upload another identical build as a workaround; escalate builds 50 and 51 to
  Apple through Feedback Assistant or Developer Support.
  Build 49 keeps paged EPUBs on the same rendered page during color-only theme
  changes, excludes off-screen columns from checkpoint locator selection, and
  gives the final CSS column a true trailing inset. Last pages now snap to an
  exact viewport offset with symmetric margins instead of remaining shifted
  right and clipping text. It carries forward build 48, which adds a persistent
  Black EPUB theme with a true-black background and
  white text. It overrides publisher-supplied content backgrounds and text
  colors so the reading surface remains consistently black and white. It
  carries forward build 47, which makes provider-originated reading progress
  eligible for Home's
  Continue Reading rail. Home now queries Kavita and Komga for in-progress
  series ordered by the provider's most recent reading activity, merges those
  results with locally recorded and cross-device Tsundoku activity, and keeps
  local activity authoritative while a newly accepted provider checkpoint may
  still lag. Cached provider in-progress aggregates populate the rail while the
  live query refreshes. It carries forward build 46, which removes the fixed
  per-destination widths from the custom iPad dock
  labels. The dock now grows from each label's rendered width on iPads,
  preventing Downloads, Settings, and other text from being clipped on the
  13-inch iPad and at larger accessibility text sizes. The existing compact
  Library layout still collapses primary labels to icons when the catalog scopes
  need the room. It carries forward build 45, which makes locally recorded and
  cross-device home activity authoritative
  for Continue Reading presentation instead of hiding it while a provider's
  aggregate in-progress counter lags. Provider-acknowledged completion now
  removes the exact resume activity directly. Synchronizable Keychain snapshots
  are updated in place instead of delete-and-recreate, avoiding a deletion
  tombstone race between devices. Visible page requests now have a bounded
  30-second attempt watchdog and three transient-failure attempts so a hung
  restored-page transfer cannot remain on Loading indefinitely while neighboring
  pages succeed. It carries forward build 43, which enlarges Continue Reading
  widget play controls and gives the small
  widget a cover-left, title-and-control-right layout. Reading Statistics now
  carries seven daily totals into small, medium, and new large weekly bar-chart
  widgets. Series book rows show downloaded, downloading, paused, and failed
  states, while both the native iPhone tab and custom iPad dock show the number
  of active book downloads. Image-package completion now uses constant-time
  incremental page/byte accounting instead of rescanning every page and
  recursively measuring the package after each transfer, and ActivityKit
  updates are coalesced to one current snapshot per second. Original page bytes
  remain untouched. It carries forward build 42's increase in background
  download concurrency from four to six transfers
  per content-server host. A live Komga simulator run completed the remaining
  120 pages of a 133-page package in about 31 seconds with no errors; eight
  transfers was rejected as too aggressive after Komga returned malformed
  responses. Downloaded page bytes remain untouched, so the speed increase does
  not change image quality. It carries forward build 41's offline library:
  completed image and EPUB
  packages own the metadata needed to open directly from the Downloads tab,
  image pages and manifests load without an active content-server client, and
  offline reading checkpoints remain durable for sync after reconnecting.
  Download storage totals now reflect the package bytes actually stored on the
  device. It carries forward build 40's removal of local history/widget resume
  activity after acknowledged
  manual Mark Read as well as Mark Unread, and migrates older partial-page
  artifacts when the content server reports no in-progress books. Active and
  paused background downloads now publish ActivityKit Live Activities with
  progress on the Lock Screen and Dynamic Island, restore after app relaunch,
  and end on completion, failure, or deletion. It carries forward build 39's
  Kavita zero-page unread mapping fix, the build 37 duplicate recent-volume
  App Entity fix, indexed Series App Entities, Read/Open Series and Search
  Library App Intents for Shortcuts, Siri, and Spotlight,
  plus Continue Reading and Reading Statistics widgets. Resume links open the
  exact live server
  checkpoint and tolerate a server profile receiving a different UUID after a
  device reset. Settled forward page counts are aggregated across devices via
  CloudKit-backed per-device daily buckets and a synchronizable Keychain mirror,
  and appear in Settings and the statistics widget. Build 41 was successfully
  archived and uploaded to App Store Connect on 2026-07-17. Build 71 is locally
  complete, signed, archived, and uploaded to App Store Connect on 2026-09-05
  using stable Xcode 26.6. App Store Connect accepted the upload and began
  processing it; it is not ready for TestFlight installation until processing
  completes. A separate App Store export verified the Apple Distribution
  signature, IPA integrity and raster icon, production push and CloudKit
  entitlements, TestFlight beta entitlement, the shared App Group on both the
  app and widget, disabled `get-task-allow`, matching app/widget dSYM UUIDs,
  version and deployment target, encryption declaration, and absence of private
  local files. Build 69 was uploaded on 2026-09-03 and is superseded by build
  71. Build 70 was signed and archived locally but was not uploaded and is also
  superseded by build 71. Build 68 is locally
  complete, signed, archived, and uploaded to App Store Connect on 2026-09-03
  using stable Xcode 26.6. App Store Connect accepted the upload and began
  processing it; it is not ready for TestFlight installation until processing
  completes. A separate App Store export verified the Apple Distribution
  signature, IPA integrity and raster icons, production push and CloudKit
  entitlements, TestFlight beta entitlement, the shared App Group on both the
  app and widget, disabled `get-task-allow`, matching app/widget dSYM UUIDs,
  version and deployment target, encryption declaration, and absence of private
  local files. Build 67 is locally
  complete, signed, archived, and uploaded to App Store Connect on 2026-09-03
  using stable Xcode 26.6. App Store Connect accepted the upload and began
  processing it; it is not ready for TestFlight installation until processing
  completes. A separate App Store export verified the Apple Distribution
  signature, IPA integrity and raster icons, production push and CloudKit
  entitlements, TestFlight beta entitlement, the shared App Group on both the
  app and widget, disabled `get-task-allow`, matching app/widget dSYM UUIDs,
  version and deployment target, encryption declaration, and absence of private
  local files. Build 66 is locally
  complete, signed, archived, and uploaded to App Store Connect on 2026-08-29
  using stable Xcode 26.6. App Store Connect accepted the upload and began
  processing it; it is not ready for TestFlight installation until processing
  completes. A separate App Store export verified the Apple Distribution
  signature, IPA integrity and raster icons, production push and CloudKit
  entitlements, TestFlight beta entitlement, the shared App Group on both the
  app and widget, disabled `get-task-allow`, matching app/dSYM UUIDs, version
  and deployment target, encryption declaration, and absence of private local
  files. Build 65 is locally
  complete, signed, archived, and uploaded to App Store Connect on 2026-08-24
  using stable Xcode 26.6. App Store Connect accepted the upload and began
  processing it; it is not ready for TestFlight installation until processing
  completes. A separate App Store export verified the Apple Distribution
  signature, IPA integrity and raster icons, production push and CloudKit
  entitlements, TestFlight beta entitlement, the shared App Group on both the
  app and widget, disabled `get-task-allow`, matching app/dSYM UUIDs, version
  and deployment target, encryption declaration, and absence of private local
  files. Build 64 is locally
  complete, signed, archived, and uploaded to App Store Connect on 2026-08-24
  using stable Xcode 26.6. App Store Connect accepted the upload and began
  processing it; it is not ready for TestFlight installation until processing
  completes. A separate App Store export verified the Apple Distribution
  signature, IPA integrity and raster icons, production push and CloudKit
  entitlements, TestFlight beta entitlement, the shared App Group on both the
  app and widget, disabled `get-task-allow`, matching app/dSYM UUIDs, version
  and deployment target, encryption declaration, and absence of private local
  files. Build 63 is locally
  complete, signed, archived, and uploaded to App Store Connect on 2026-08-24
  using stable Xcode 26.6. App Store Connect accepted the upload and began
  processing it; it is not ready for TestFlight installation until processing
  completes. A separate App Store export verified the Apple Distribution
  signature, IPA integrity and raster icons, production push and CloudKit
  entitlements, TestFlight beta entitlement, the shared App Group on both the
  app and widget, disabled `get-task-allow`, matching app/dSYM UUIDs, version
  and deployment target, encryption declaration, and absence of private local
  files. Build 62 is locally
  complete, signed, archived, and uploaded to App Store Connect on 2026-08-06
  using stable Xcode 26.6. App Store Connect accepted the upload and began
  processing it; it is not ready for TestFlight installation until processing
  completes. A separate App Store export verified the Apple Distribution
  signature, IPA integrity and icons, production push and CloudKit entitlements,
  TestFlight beta entitlement, the shared App Group on both the app and widget,
  disabled `get-task-allow`, matching app/dSYM UUIDs, version and deployment
  target, encryption declaration, and absence of private local files. Build 61 is locally
  complete, signed, archived, and uploaded to App Store Connect on 2026-08-06
  using stable Xcode 26.6. App Store Connect accepted the upload and began
  processing it; it is not ready for TestFlight installation until processing
  completes. A separate App Store export verified the Apple Distribution
  signature, IPA integrity and icons, production push and CloudKit entitlements,
  TestFlight beta entitlement, the shared App Group on both the app and widget,
  disabled `get-task-allow`, matching app/dSYM UUIDs, version and deployment
  target, encryption declaration, and absence of private local files. Build 60 is locally
  complete, signed, archived, and uploaded to App Store Connect on 2026-08-04
  using stable Xcode 26.6. App Store Connect accepted the upload and began
  processing it; it is not ready for TestFlight installation until processing
  completes. A separate App Store export verified the Apple Distribution
  signature, IPA integrity and icons, production push and CloudKit entitlements,
  TestFlight beta entitlement, the shared App Group on both the app and widget,
  disabled `get-task-allow`, matching app/dSYM UUIDs, version and deployment
  target, encryption declaration, and absence of private local files. Build 59 is locally
  complete, signed, archived, and uploaded to App Store Connect on 2026-08-03
  using stable Xcode 26.6. App Store Connect accepted the upload and began
  processing it; it is not ready for TestFlight installation until processing
  completes. A separate App Store export verified the Apple Distribution
  signature, IPA integrity and icons, production push and CloudKit entitlements,
  TestFlight beta entitlement, disabled `get-task-allow`, matching app/dSYM
  UUIDs, version and deployment target, encryption declaration, and absence of
  private local files. Build 58 is locally
  complete, signed, archived, and uploaded to App Store Connect on 2026-08-03
  using stable Xcode 26.6. App Store Connect accepted the upload and began
  processing it; it is not ready for TestFlight installation until processing
  completes. A separate App Store export verified the Apple Distribution
  signature, IPA integrity and icons, production push and CloudKit entitlements,
  TestFlight beta entitlement, disabled `get-task-allow`, matching app/dSYM
  UUIDs, version and deployment target, encryption declaration, and absence of
  private local files. Build 57 is locally
  complete, signed, archived, and uploaded to App Store Connect on 2026-08-02
  using stable Xcode 26.6. App Store Connect accepted the upload and began
  processing it; it is not ready for TestFlight installation until processing
  completes. A separate App Store export verified the Apple Distribution
  signature, IPA integrity, production push and CloudKit entitlements,
  TestFlight beta entitlement, disabled `get-task-allow`, matching app/dSYM
  UUIDs, version and deployment target, and absence of private local files.
  Build 56 is locally
  complete, signed, archived, and uploaded to App Store Connect on 2026-08-02
  using stable Xcode 26.6. App Store Connect accepted the upload and began
  processing it; it is not ready for TestFlight installation until processing
  completes. A separate local App Store export verified IPA integrity, the
  Apple Distribution signature, production push and CloudKit entitlements,
  TestFlight beta entitlement, disabled `get-task-allow`, matching app/dSYM
  UUIDs, version and deployment target, encryption declaration, and absence of
  the ignored Kavita credential file. Build 55 is locally
  complete, signed, archived, and uploaded to App Store Connect on 2026-07-30
  using stable Xcode 26.6. App Store Connect accepted the upload and began
  processing it; it is not ready for TestFlight or review selection until
  processing completes.
  Build 54 is locally
  complete, signed, archived, and uploaded to App Store Connect on 2026-07-30
  using stable Xcode 26.6. App Store Connect accepted the upload and began
  processing it; it is not ready for TestFlight or review selection until
  processing completes. Build 53 is locally
  complete, signed, archived, and uploaded to App Store Connect on 2026-07-30
  using stable Xcode 26.6. App Store Connect accepted the upload and began
  processing it; it is not ready for TestFlight or review selection until
  processing completes. Build 52 is locally
  complete, signed, archived, and uploaded to App Store Connect on 2026-07-30
  using stable Xcode 26.6. App Store Connect accepted the upload and began
  processing it; it is not ready for TestFlight or review selection until
  processing completes. Build 51 is locally
  complete, signed, archived, and uploaded to App Store Connect on 2026-07-29
  using stable Xcode 26.6. App Store Connect validated the binary with SDK and
  platform `23F81a`; its TestFlight status and group controls still had not been
  created several hours later. Build 50 has the same failure and is superseded
  by build 51. Build 49 remains usable by existing internal testers, but App
  Store Connect blocks adding it to an external group because it was compiled
  with beta Xcode.
- App Store Connect Apple ID: `6791371915`.
- Bundle ID: `com.kramji12.KomgaReader`.
- Apple team: `Y6MB8N45Y8`.
- CloudKit container: `iCloud.com.kramji12.KomgaReader`.
- Build 71's full suite passed 166, failed 0, and skipped one credential-gated
  live test under stable Xcode 26.6 on the iOS 26.5 Tsundoku iPhone 17 Pro
  simulator. The focused EPUB suite passed 25 of 25 tests, including adjacent
  prefetch policy, directional transition labeling, overscroll boundaries,
  page math, and WebKit rendering. A fresh generic Release simulator build and
  static analyzer run completed with no diagnostics. Runtime validation used
  Sword Art Online 19: Moon Cradle at `Page 3 of 3` in Section 14 of 44. A
  60-fps recording confirmed that the pre-rendered Section 15 glided over
  Section 14 immediately after release with the directional Section card, no
  loading pill, blank frame, or flash. The reverse pull reused the retained
  Section 14 view and restored `Page 3 of 3`. Update-install restoration also
  opened without an error alert. The reader was explicitly closed from the
  restored Section 14 bottom, retaining the original live Kavita 32-percent
  checkpoint.
- Build 68's full suite passed 163, failed 0, and skipped one credential-gated
  live test under stable Xcode 26.6 on the iOS 26.5 Tsundoku iPhone 17 Pro
  simulator. The focused EPUB suite passed 22 of 22 tests, including WebKit
  coverage for final-partial-viewport page reporting and policy coverage for
  forward, backward, and sub-threshold section overscrolls. A fresh generic
  Release simulator build and static analyzer run completed with no diagnostics.
  Runtime validation reproduced Sword Art Online 19: Moon Cradle at the bottom
  of Section 14 of 44, confirmed its corrected `Page 3 of 3` label, pulled
  forward to Section 15 Page 1, and pulled backward to Section 14 Page 3. The
  reader was closed from the restored Section 14 bottom, retaining the original
  live Kavita 32-percent checkpoint.
- Build 67's full suite passed 161, failed 0, and skipped one credential-gated
  live test under stable Xcode 26.6 on the iOS 26.5 Tsundoku iPhone 17 Pro
  simulator. The focused reader-presentation suite passed 5 of 5 tests. A fresh
  generic Release simulator build and static analyzer run completed with no
  diagnostics. Runtime validation confirmed an EPUB and an image reader each
  survived a normal switch to Safari and returned directly after a forced
  process termination/cold launch. The explicit Close action removed the saved
  session, and no pages were turned during validation.
- Build 66's full suite passed 159, failed 0, and skipped one credential-gated
  live test under stable Xcode 26.6 on the iOS 26.5 Tsundoku iPhone 17 Pro
  simulator. The focused system-integration suite passed 11 of 11 tests. A
  fresh generic Release simulator build and static analyzer run completed with
  no diagnostics. Runtime validation first reproduced the cold-launch error on
  a real Kavita EPUB route, then confirmed the fixed signed Debug build opened
  Rascal Does Not Dream of Bunny Girl Senpai, Vol. 1 directly in the EPUB
  reader after termination. No page was turned, so provider progress was not
  changed.
- The post-build-65 review suite passed 158, failed 0, and skipped one
  credential-gated live test under stable Xcode 26.6 on the iOS 26.5 iPhone 17
  Pro simulator. Focused EPUB, provider-ownership, and system-integration
  coverage passed 34 of 34 tests. A fresh generic Release simulator build and
  static analyzer run completed with no diagnostics. A signed Debug build
  launched successfully and read-only smoke testing rendered cached Home
  content, live Library series and collections, collection details, and live
  Search results without changing provider progress.
- Build 65's full suite passed 154, failed 0, and skipped one credential-gated
  live test under stable Xcode 26.6 on an iOS 26.5 iPhone 17 Pro simulator. The
  focused EPUB, Kavita, checkpoint, and merge suite passed 54 of 54 tests. A
  provider-level regression test reproduced an older and newer XPath within
  the same EPUB section, verified that the newer locator was sent to Kavita,
  and confirmed that the durable pending checkpoint cleared only after the
  provider acknowledged the write. Separate coverage verified that the marked
  first-section sentinel decodes to section one, while Kavita raw page zero
  remains unread even when Mark Unread retains that marker.
- Build 62's full suite passed 149, failed 0, and skipped one credential-gated
  live test under stable Xcode 26.6 on an iOS 26.5 iPhone 17 Pro simulator. The
  focused system-integration suite passed 8 of 8 tests. Updating the app in
  place retained the existing small widget and its data; it rendered a real One
  Piece cover, title, Page 3 progress, and play control in Default, Dark, Clear,
  and Tinted appearances. Tapping it opened One Piece - Digital Colored Comics
  Volume 2 at Page 3 of 209. Closing the reader synchronized the same Page 3
  checkpoint, so live Kavita progress was not changed by validation.
- Build 61's full suite passed 149, failed 0, and skipped one credential-gated
  live test under stable Xcode 26.6 on an iOS 26.5 iPhone 17 Pro simulator. The
  focused boundary/progress suite passed 15 of 15 tests, including forward
  first-page entry, backward final-page entry, transition motion, callback
  gating, and independent cross-book checkpoints. Runtime UI validation was not
  repeated because the project's only simulator was shut down after the test
  run; deterministic boundary policy and the complete compiled suite passed.
- Build 60's full suite passed 148, failed 0, and skipped one credential-gated
  live test under stable Xcode 26.6 on an iOS 26.5 iPhone 17 Pro simulator. The
  focused system-integration suite passed 8 of 8 tests, including malformed
  placeholder identities and shared-snapshot validation. A widget placed before
  installing the fixed build retained its placement and rendered the real One
  Piece cover, title, progress, and play control after the update. Its tap opened
  One Piece - Digital Colored Comics Volume 2 at the existing Page 3 checkpoint.
  Replaying the old `server=preview` link opened Tsundoku without an error alert
  or a bogus series route.
- Build 59's full suite passed 146, failed 0, and skipped one credential-gated
  live test under stable Xcode 26.6 on an iOS 26.5 iPhone 17 Pro simulator.
  Focused transition, wide-page, and progress coverage passed 17 of 17 tests.
  Live Kavita validation moved One Piece - Digital Colored Comics from Volume 2
  to Volume 1 and immediately back to Volume 2. Both destination cards were
  visible over already-rendered pages, the reverse transition reused the
  retained book, and both live checkpoints were restored and verified after
  the reader closed.
- Build 58's full suite passed 144, failed 0, and skipped one credential-gated
  live test under stable Xcode 26.6 on an iOS 26.5 iPhone 17 Pro simulator.
  Focused wide-page, book-boundary, and progress coverage passed 15 of 15 tests.
  Live Kavita validation transitioned One Piece - Digital Colored Comics from
  Volume 1 to Volume 2 with the incoming first page rendered. The outgoing
  checkpoint synchronized immediately while Volume 2's initial restore wrote
  nothing. Readback confirmed both live checkpoints were restored to their
  originals: Volume 1 raw page 29 and Volume 2 raw page 0.
- Build 57's full suite passed 136, failed 0, and skipped one credential-gated
  live test under stable Xcode 26.6 on an iOS 26.5 iPhone 17 Pro simulator.
  The focused preload suite passed 9 of 9 tests. Live Kavita validation used
  One Piece - Digital Colored Comics Volume 1 with its compressed pages already
  cached, confirming the remaining work was local decode/render rather than
  network transfer. Full-resolution color pages rendered successfully during
  rapid navigation, and the original Kavita checkpoint was restored.
- Build 56's full suite passed 135, failed 0, and skipped one credential-gated
  live test under stable Xcode 26.6 on an iOS 26.5 iPhone 17 Pro simulator.
  The focused preload suite passed 8 of 8 tests, and the live Kavita vertical
  reader check passed on One Piece - Digital Colored Comics Volume 1.
- Build 55's full suite passed 133, failed 0, and skipped one credential-gated
  live test under stable Xcode 26.6 on an iOS 27.0 iPhone 17 Pro simulator.
  Focused Kavita and Home-state coverage passed 32 of 32 tests. A live,
  idempotent Kavita series-unread request for Assassination Classroom returned
  successfully and readback remained no progress; simulator inspection
  confirmed 0 of 27 books read and the corrected Home cover overlays.
- Build 54's full suite passed 130, failed 0, and skipped one credential-gated
  live test. Its focused Continue Reading suite passed 9 of 9 tests. An iOS
  27.0 iPhone 17 Pro live Kavita run confirmed that the play control opened We
  Never Learn Volume 10 directly at its current Page 11 checkpoint, while the
  surrounding cover opened only the series detail screen.
  Build 53's full suite passed 129, failed 0, and skipped one credential-gated
  live test. Its focused setup and restored-page suite passed 13 of 13 tests,
  and the live Kavita restored-page check passed on an iOS 27.0 iPhone 17 Pro
  simulator.
  Build 52's full suite passed 127, failed 0, and skipped one credential-gated
  live test under stable Xcode 26.6 on an iOS 26.5 iPad Air 11-inch simulator.
  A clean-install simulator run confirmed the setup check reaches a terminal
  no-account state without a spinner and Check Again completes normally.
  Build 51's full suite passed 124, failed 0, and skipped one credential-gated
  live test under stable Xcode 26.6 on an iOS 26.5 iPhone 17 Pro simulator.
  A separate pre-upload App Store export verified the Apple Distribution
  signature, IPA integrity, production push and CloudKit entitlements,
  TestFlight beta entitlement, disabled `get-task-allow`, embedded app-group
  access, symbols, version, deployment target, and encryption declaration.
  Build 49's focused EPUB suite passed 19 of 19 tests on the iOS 27.0 iPhone 17
  Pro simulator, including WebKit checks for visible-column locator selection,
  exact rendered-page theme restoration, and symmetric final-page margins. The
  full suite passed 124, failed 0, and skipped one credential-gated live test. A
  separate read-only live Kavita check reproduced Sword Art Online 19: Moon
  Cradle section 11 and confirmed page 2 now lands at the full viewport offset
  with 24-point left and right margins. Build 47's focused Continue
  Reading/provider suite passed 31 of 31 tests. A live Kavita query returned the
  server's current in-progress series and specifically resolved Sword Art
  Online 19: Moon Cradle at 9 of 44 pages without opening it in Tsundoku. Build
  46's focused dock suite passed 2 of 2 tests on the iOS 27.0 13-inch iPad Pro
  simulator. The last complete iOS 26.5 result remains 117 passed, 0 failed, and
  one credential-gated live test skipped. The live Kavita suite also passed
  separately against Kavita 0.9.0.2, including
  decoded Manga and Comics pages, standalone-book and volume naming, exact
  unread progress removal, and restored original read state.
- This directory is a Git worktree whose private Forgejo remote is named
  `forgejo` and points to `https://forgejo.ram-home.org/kiran/tsundoku.git` on
  branch `main`. The separate `origin` remote points to GitHub; do not use a
  Forgejo token with it.
- The GitHub repository (`origin`, KiranTheRam/tsundoku) is **public**.
  Update it only when Ram asks, and never push Forgejo history to it
  directly: commit `f557811` added two App Store Connect screenshots with
  account details (`Integration/Completion119/app-store-submission.jpg`
  and `testflight.jpg`; removed from the tree in `dff93b6`), and they must
  not reach GitHub. GitHub's `main` is Forgejo's `main` with those two
  files filtered out of history, so its commit IDs differ from Forgejo's
  from `f557811` on. To update it: clone Forgejo `main` alone into a
  scratch folder (`git clone --no-local --single-branch --branch main`),
  run `git filter-repo --force --invert-paths --path
  Integration/Completion119/app-store-submission.jpg --path
  Integration/Completion119/testflight.jpg --prune-empty never
  --prune-degenerate never`, check that GitHub's current `main` is an
  ancestor of the result (the filter is deterministic, so it should be a
  fast-forward) and that the final tree matches Forgejo's, scan the new
  commits for secrets, then push only `main` (no tags or other branches)
  with the `gh` login. Already public through GitHub: the Komga and Kavita
  hostnames, team ID, bundle ID, App Store Connect app ID and the commit
  author email. Screenshots under `Integration/` show test fixtures and
  pages from commercial books and manga.
- The annotated Forgejo rollback tag
  `checkpoint/pre-code-review-2026-08-25-build-65` resolves to pre-review commit
  `0f7300e28d948df7e1c96ddfc8c976b720a919bb`.
- `project.yml` is the project source of truth; the generated
  `Tsundoku.xcodeproj` is also checked in for convenience. Legacy bundle,
  CloudKit, Keychain, background-session/task, and OAuth identifiers retain
  their KomgaReader-era values so upgrades preserve identity and user data.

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
- In vertical mode, the current page is sampled near the top reading line, not
  viewport center, to avoid skipping short pages.
- Opening a vertical or RTL reader must not accidentally write the last page.
- Paged preloading keeps two pages behind and six pages ahead. Vertical
  continuous preloading keeps three pages behind and ten pages ahead, and the
  entire window is decoded and display-ready off the main thread.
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
- EPUB reader edge taps paginate only in paged mode; scrolling-mode taps only
  toggle dark chrome. Paged EPUB also supports horizontal swipes and its bottom
  arrows turn rendered pages, crossing spines only at page boundaries. Server
  HTML is sanitized and may load only same-origin resources through the
  `tsundoku-resource` scheme. Preserve percent-encoded Kavita `book-resources`
  file paths and derive response MIME types from their `file` query item.
- EPUB taps hit-test links first (`EPUBLinkHitTest`). Kavita internal anchors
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
- Haptics use `.sensoryFeedback` only for manual mark read/unread outcomes
  (`ManualSyncFeedback` predicate, unit tested), bookmark toggles, scrubbing,
  book boundaries, and download completion. The mark-feedback trigger lives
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
- App Intents expose library search and indexed series entities to Shortcuts,
  Siri, and Spotlight. Read/Open Series resumes the preferred incomplete book or
  opens the series page when no reading has started.
- Continue Reading widgets show shared cover artwork and exact resume links in
  small, medium, and large sizes. They list Home's Continue Reading rail in
  its order: after each load Home calls `publishWidgetContinueReading`,
  which fetches the first eight series' books and picks the book the play
  button opens (preferred local book, else `SeriesBookOrdering
  .inProgressBook`) at its newest page (`WidgetContinueReadingPolicy`).
  Reading on the device is laid over the stored rail at once. A resolved
  rail is reused for five minutes while its series are unchanged. Before
  Home has published a rail the widgets fall back to local reading
  history. An item without a known book has an empty `bookID`, shows "In
  progress" and opens the series page. Reading Statistics widgets and Settings show
  pages read today and this week across devices. The Home Screen widgets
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

Host state at handoff:

- Stable Xcode 26.6 (`17F113`) is installed at `/Applications/Xcode.app` and is
  the active `xcode-select` developer directory. Xcode 27.0 beta (`27A5218g`)
  remains installed at `/Applications/Xcode-beta.app`; prefix commands with its
  `DEVELOPER_DIR` only when explicitly validating against the beta toolchain.
- Useful iOS 27.0 simulator IDs:
  - iPhone 17 Pro: `92B34D24-64C7-4BCF-BA4C-EA871D5088FD`
  - iPad Pro 13-inch (M5): `D3514670-5E11-4EC0-9841-CD519DA0160B`
- iOS 26.5 simulator devices are available again. Build 51's full suite used
  iPhone 17 Pro `40142E86-EF3D-4E05-8844-533AA130D19D`.
- Tracker workstreams 01–04 use iPhone 17 Pro
  `01462DD3-FC6E-442E-A27D-4FDC23075B13`, whose Keychain retains the two test-
  account OAuth sessions, and 13-inch iPad
  `56AFE8F8-7D33-4A2C-B600-EEF0CA2E75C7`. Do not erase/reset the iPhone, change
  the bundle identifier, or disconnect those accounts without a test requiring
  reauthorization. Use external Derived Data under
  `/Volumes/Samsung 2TB/AI/XcodeDerivedData/Tsundoku` because the host volume is
  constrained. `ScreenshotStudio` and `TsundokuShots` beside it hold the App
  Store screenshot builds that `Build/Shots` scripts read; put other one-off
  derived data, test results and logs in a scratch folder and delete them
  afterwards.
- On 2026-07-17 the simulator device set briefly lived on the Samsung 2TB
  external drive via a `~/Library/Developer/CoreSimulator` symlink; the
  simulator service cannot use that volume (macOS denies it removable-volume
  access), so the two devices above were copied back to the local disk and the
  symlink removed. The external copy remains at
  `/Volumes/Samsung 2TB/Xcode-External/CoreSimulator` and is stale.
- Simulator builds must not pass `CODE_SIGNING_ALLOWED=NO` when the app will be
  launched: without entitlements the CloudKit container is nil and the app
  crashes at startup. Plain test runs are fine with it.
- There are duplicate iOS 27 simulators with the same device names. Prefer exact
  IDs/destinations; name-based automation has selected the wrong runtime before.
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
- Dedicated build 133 test simulators (iOS 26.5, connected to the live Kavita
  server through Add Server): Tsundoku iPhone 17 Pro
  `C6AC57C4-1681-4A1A-BECF-135B6777A019` and Tsundoku iPad mini (A17 Pro)
  `3A0E6D0B-4F5A-44B0-AC22-2295F2A4237F`. They hold no other downloads, so UI
  tests may clear their Downloads. iPhone 18 needs the iOS 27.2 runtime
  (about 8 GB), which is not installed.
- Disk space is often critically low. Check `df -h /` before builds. It is safe
  to remove disposable `DerivedData`, `.archive-derived-data`, and exported IPA
  directories, but preserve user source/data and the latest archive as needed.
- `Build/` is ignored by Git. Keep `ExportOptions.plist` (upload),
  `ExportOptions-132-local.plist` (local verification export), `verify.py`,
  `Shots/` (App Store screenshot studio and its images), the `Scripts` link
  (temporary UI-test projects generated into `Build/` need it), and archives
  of builds TestFlight can still install (uploaded within 90 days). dSYMs are
  uploaded with each build, so older archives are not needed. Put test
  results and logs in a scratch folder, or delete them after a build.

Regenerate after changing `project.yml` when XcodeGen is available:

```sh
xcodegen generate
```

Run unit tests on the known iOS 27.0 simulator:

```sh
DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer xcodebuild test -quiet \
  -project Tsundoku.xcodeproj \
  -scheme Tsundoku \
  -destination 'platform=iOS Simulator,id=92B34D24-64C7-4BCF-BA4C-EA871D5088FD' \
  -only-testing:TsundokuTests \
  CODE_SIGNING_ALLOWED=NO
```

Because quiet XCTest output may omit the summary, inspect the newest result:

```sh
find "$HOME/Library/Developer/Xcode/DerivedData" -path '*.xcresult' -type d -print0 \
  | xargs -0 ls -td | head -1 \
  | xargs -I{} xcrun xcresulttool get test-results summary --path '{}' --compact
```

Use XcodeBuildMCP for simulator UI work when available. Under Xcode 27.0 the
bundled AXe 1.8.0 reported taps as successful but they never reached the
simulator. Build 87 used a temporary XCUITest target generated from an
ignored spec that includes `project.yml` instead (see
`Integration/FEATURES_BUILD_87.md`). `simctl io screenshot` cannot write to the
external drive, so save frames on the local disk. Always inspect its
session defaults first. With duplicate simulator names, confirm the exact device
that actually booted using `xcrun simctl list devices | rg '\(Booted\)'`.

## Signing and TestFlight

For a TestFlight release:

1. Increment `CURRENT_PROJECT_VERSION` in `project.yml`. If you do not regenerate
   the project, also update both build configurations in
   `Tsundoku.xcodeproj/project.pbxproj`.
2. Run the tests and proportionate simulator/live checks.
3. Archive with automatic signing:

```sh
rm -rf .archive-derived-data "Build/Tsundoku-<BUILD>.xcarchive"
xcodebuild archive -quiet \
  -project Tsundoku.xcodeproj \
  -scheme Tsundoku \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "Build/Tsundoku-<BUILD>.xcarchive" \
  -derivedDataPath .archive-derived-data \
  DEVELOPMENT_TEAM=Y6MB8N45Y8 \
  CODE_SIGN_STYLE=Automatic \
  -allowProvisioningUpdates
```

4. Verify the archive build number and entitlements. App icons must be valid
   raster assets; an earlier SVG icon caused `ITMS-90013 Corrupt Image File`.
   Export locally with `Build/ExportOptions-132-local.plist` to
   `Build/Tsundoku-<BUILD>-local`, then run `python3 Build/verify.py <BUILD>`
   from the repository root (signature, entitlements, versions, dSYMs,
   icons, private files).
5. Upload using the local (Git-ignored) `Build/ExportOptions.plist`:

```sh
rm -rf "Build/Tsundoku-<BUILD>-export"
xcodebuild -exportArchive \
  -archivePath "Build/Tsundoku-<BUILD>.xcarchive" \
  -exportPath "Build/Tsundoku-<BUILD>-export" \
  -exportOptionsPlist Build/ExportOptions.plist \
  -allowProvisioningUpdates
```

Wait for `Upload succeeded` and report that Apple is processing the build. The
Xcode account/signing session currently works. The Chrome App Store Connect
session was expired when last checked; command-line upload does not depend on it.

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
