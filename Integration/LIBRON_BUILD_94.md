# Libron EPUB font — build 94

## Change

Reader Options now offers Libron alongside the existing EPUB font choices. The
app bundles Libron v0.25's regular, italic, bold, and bold italic WOFF2 faces and
its SIL Open Font License notice. A dedicated `tsundoku-font` WebKit scheme
serves only those four bundled files, so the font works with downloaded books
while offline and cannot be redirected to a server or arbitrary bundle path.
Libron is applied only when selected; Book default and existing saved choices
retain their behavior. System fallbacks cover characters Libron lacks.

Changing fonts reflows EPUB text and can change the displayed page count. The
reader continues restoring the text locator after `document.fonts.ready`.

## Validation

- The two new Libron tests passed. They verify preference round-trip and the
  presence of all four faces and license in the app bundle, then load all four
  styles in a `WKWebView` using the same bundled-font scheme as the reader.
- The first focused EPUB run passed 40 tests and hit the previously documented
  offscreen WebKit positioning flake. It also failed on a standalone retry. The
  final complete configured-iPhone suite passed 323 tests, zero failures, and
  two credential-gated skips, including that WebKit test.
- Fresh generic Release simulator analysis completed without diagnostics.
- `Build/Tsundoku-94.xcarchive` and a separate local App Store export passed
  ZIP integrity, exported app/widget Apple Distribution signature validation,
  matching version 1.1 build 94 values and app dSYM UUID, production push and
  CloudKit, TestFlight and App Group entitlements, disabled `get-task-allow`,
  raster icons, encryption declaration, and private-file checks. The exported
  app contains the four WOFF2 files and the license notice.

## Distribution

The checked-in `Build/ExportOptions.plist` uploaded build 94. App Store Connect
reported `Upload succeeded` at 13:05 EDT on 2026-10-04 and confirmed that the
package is processing. Processing does not confirm TestFlight installation
availability. Build 94 was not submitted for App Review or released to the App
Store. No reader was opened and no provider or tracker state changed during
validation.
