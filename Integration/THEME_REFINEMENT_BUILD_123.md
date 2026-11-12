# Theme refinement — version 1.3 build 123

Branch `claude/theme-refinement`, cut from Forgejo main `b44f889` on
2026-11-11 at Ram's request to refine the app themes.

## Problems found (baseline screenshots, all themes, light and dark)

- Navigation titles stayed in the system font while section headers used the
  theme display face (Kissa showed a sans "Home" above a serif "Pinned").
- The root `.foregroundStyle(ink)` hides the accent on plain controls, so
  themes differed mostly by background colour.
- Spectrum's slate Settings accent made the selected theme ring look grey.
- Screentone dark was nearly indistinguishable from Default dark.
- Kissa's "paper grain" was vertical 5-pt pinstripes.
- Theme picker previews were generic bars.

## Changes

- `NavigationTitleTypography` (DesignSystem.swift) applies each theme's display
  face to UIKit navigation titles through the legacy title attributes on the
  appearance proxy and live bars. Backgrounds and the native scroll-edge effect
  are untouched. Default returns nil and keeps system titles. Title colour is a
  trait-resolved dynamic colour so forced-dark sheets stay legible.
- `AppThemeDesign.backgroundTexture/textureOpacity` with `ThemeTextureLayer`:
  Kissa paper grain (seeded, seamless 180-pt tile) and Screentone 45-degree
  halftone (6-pt tile). Tiles are rendered once and cached.
- `displayHeader()` labels tint their symbol with the theme accent; active
  star/pin series toolbar states use the series accent.
- Spectrum Settings accent: `#2563EB` light / `#60A5FA` dark.
- Theme picker cards preview display face, cover radius/shadow, texture and
  accent; the selected checkmark sits top-trailing.

## Validation

- Full iPhone 17 Pro Max (iOS 26.5) simulator suite: 466 passed, 0 failed,
  2 credential-gated skips. New `AppThemeDesignTests` cover textures, tile
  caching, Default title passthrough, theme faces and the Spectrum accent.
  One earlier full run failed to launch the host ("Busy" preflight) while a
  concurrent UI run used another simulator; the rerun passed.
- Screenshots of Home, Library, Dandadan series detail and Settings for all
  four themes in light and dark on the 13-inch iPad simulator
  (`4707E73A-…`), driven by an uncommitted XCUITest harness under `Build/`
  that injects the theme through the UserDefaults argument domain. The
  iPad's stored theme setting was unchanged afterward.
- Not checked: iPhone-sized layouts on the live library, Accessibility text
  sizes.

## Distribution

Signed Release archive `Build/Tsundoku-123.xcarchive` (app and widget build
123, version 1.3). Export with the checked-in `Build/ExportOptions.plist`
uploaded directly; App Store Connect reported "Upload succeeded" at 19:10:31
EST on 2026-11-11 and began processing. Tester availability not verified. No
public App Store submission.

## Build 124 follow-up (2026-11-12)

The series detail sort control ("Ascending/Descending") moves about 10 points
closer to the header card via negative top padding on the section header,
keeping its 44-point hit target; the gap below it is unchanged.
`listSectionSpacing` was tried first and had no visible effect. Full suite:
466 passed, 0 failed, 2 gated skips. App Store Connect reported "Upload
succeeded" at 11:18:36 EST and began processing build 124.
