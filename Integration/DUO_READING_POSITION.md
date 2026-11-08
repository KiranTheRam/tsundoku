# Duo reading-position preservation

Development branch: `duo-support`, created from Forgejo `main` at `c45a98e`.
Version/build remains 1.1/116 during development. No archive, export, or
TestFlight upload was requested or performed.

## Behavior

- Image-reader identity no longer depends on the viewport's aspect ratio.
  The same collection controller and selected book survive opening, partial
  folding, closing, rotation, and ordinary window resizing.
- The controller retains the chronological page and split-page segment. It
  rebuilds automatic spreads in place and restores a vertical reading-line
  anchor as a fraction of the image's height, including changes that keep the
  same aspect-ratio category. Invalid/zero intermediate sizes are ignored.
- Layout callbacks cannot settle reading progress, record statistics, or request
  an adjacent book. A new deliberate drag, grid/slider jump, or page turn can
  record progress normally after resizing.
- EPUB reflow retains its DOM paragraph and, for paged long paragraphs, a text
  range within it. Vertical EPUB restores the paragraph-relative reading line.
  Repeated intermediate sizes reuse that anchor rather than sampling a new
  paragraph from the temporarily displaced viewport.
- Reflow updates rendered page counts while retaining the reading percentage;
  fitting more text must not turn a layout change into completion on exit.
  Layout-generated scroll events cannot schedule settled progress.
- Final automatic checkpoint/toast requests occur on explicit reader Close,
  rather than `onDisappear`, which may occur during presentation changes.
  Within-reader checkpoints remain silent; normal Close feedback is preserved.

## Validation

Toolchain: Xcode 27.1 (27A9275), iOS 27.1 iPhone Duo simulator
`06684FC9-C971-4158-8C68-19CE63841FF3`. Simulator controls are in Device Hub
(`com.apple.dt.Devices`), including Closed, Partially Open, and Open.

- Focused manga/navigation/reporting tests: 20 passed, zero failures.
- Initial EPUB reflow regression test: passed in both paged and scrolling modes.
- Final complete suite: 447 passed, zero failures, two credential-gated skips
  (449 tests; one test also has dynamic parameter cases).
- Final generic Release simulator analysis: passed without diagnostics.
- Final-source signed Debug app built, installed, and launched on Duo at Home.
- The initial full run caught a vertical end-position regression introduced
  while retaining layout-only percentages. Explicit settled reports now refresh
  the anchor/percentage; the complete final rerun passed. Failed-run automatic
  diagnostic collection stalled after tests finished, so final validation used
  `-collect-test-diagnostics never` with the normal test assertions intact.
- The initial manga layout implementation reentered initial collection layout;
  the controller now guards its layout application, and the focused/full final
  suites passed. No release or upload used the intermediate implementation.

Signed local Debug app connected to real Kavita using the ignored credentials.
Native Closed/Open/Partially Open/Closed checks exercised:

- We Never Learn, Volume 14, page 49 in paged RTL mode: same book/page, no toast,
  and exact server progress response unchanged after folding.
- A deliberate vertical gesture moved to a partial position on page 51.
  Repeated folding retained the visible image region and page 51. Returning to
  the closed size restored the same visual offset.
- Dune Messiah, section 12: initial paged content retained through folding and
  exact server checkpoint response unchanged. A deliberate next-page action
  was then exercised; refolding returned to rendered page 2 of 23.
- Dune Messiah vertical mode retained the same paragraph and visual offset
  through Closed/Open/Partially Open/Closed.
- Closing each reader produced the expected final Kavita sync toast.

Manga and EPUB mode settings were returned to their original paged values.
Deliberate test reading changed the manga page and EPUB locator; the original
Kavita `pageNum` and `bookScrollId` were restored and independently read back
for both test books. Server audit/read timestamps and local history/statistics may reflect the deliberate test actions.
No tracker account was connected and no tracker mutation was enabled.
Temporary sign-in test code and credential copies were removed. The original
ignored `kavita_creds.txt` was neither modified nor committed.

Physical-device fold behavior remains to be checked when hardware is available.
