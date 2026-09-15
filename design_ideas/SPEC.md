# Theming Tsundoku — implementation notes

Companion to the mockups in `index.html`. Nothing here has been implemented; this
is what it would take. No file outside `design_ideas/` has been modified.

## Where the app stands today

The app has no theme layer at all. Its entire visual identity is four things:

| What | Where | Value |
|---|---|---|
| Accent | `Tsundoku/Resources/Assets.xcassets/AccentColor.colorset` | `#466AFA`, dark variant `#7B93FF` |
| Accent application | `TsundokuApp.swift` | `.tint(Color(.accent))` at the app root — iOS 26.5 ignores `NSAccentColorName` at runtime, so the asset alone is not enough (noted in `AGENTS.md`) |
| Surfaces | `UI/Shared/DesignSystem.swift` | `cardSurface()` / `floatingSurface()`, both `.regularMaterial` + hairline |
| Geometry | `DesignTokens` | radii 12 / 16 / 22 / 18, hairline `.08`, shadow opacities `.12` / `.16` |

Everything else follows the system light/dark appearance. That is the whole
surface a theme has to change, which is why this is a contained piece of work.

## The shape of the change

`DesignTokens` is an `enum` of static constants. A theme needs the same values to
vary at runtime, so it becomes a value type resolved from the environment:

```swift
struct AppTheme: Sendable, Equatable {
    // identity
    let id: ThemeID
    let name: String
    let supportedAppearances: Set<ColorScheme>   // Sumi is dark-only

    // colour — resolved against the active ColorScheme
    func background(_ s: ColorScheme) -> Color
    func surface(_ s: ColorScheme) -> Color
    func accent(_ s: ColorScheme) -> Color
    func unreadBadge(_ s: ColorScheme) -> BadgeStyle   // .filled(Color) | .outlined(Color)

    // geometry
    let cardCornerRadius: CGFloat
    let panelCornerRadius: CGFloat
    let dockCornerRadius: CGFloat
    let readerPanelCornerRadius: CGFloat    // unchanged across themes — see below

    // material
    let surfaceStyle: SurfaceStyle          // .material | .solid
    let hairlineOpacity: Double
    let hairlineWidth: CGFloat
    let cardShadow: ShadowSpec              // Screentone needs radius 0 + offset
    let floatingShadow: ShadowSpec

    // type
    let displayDesign: Font.Design          // .default | .rounded | .serif
    let displayWeight: Font.Weight
    let displayTracking: CGFloat
    let bodySizeDelta: CGFloat              // Clear steps up

    // density
    let minimumTarget: CGFloat              // 44, or 52 for Clear
    let railSpacing: CGFloat
}
```

Injected the same way the existing services are — `@MainActor @Observable`
through the SwiftUI environment, per `AGENTS.md`'s architecture map. Call sites
keep their current shape: `cardSurface()` and `floatingSurface()` stay as `View`
extensions and read the theme from the environment instead of from static
constants, so the ~40 existing call sites do not change.

### Persistence

The selection is one enum case. It belongs with the other durable preferences:

- `@AppStorage` is enough for the setting itself, and matches how
  `iPadNavigationPlacement` and `series.booksDescending` are already stored.
- To follow the existing pattern for cross-device settings, it should also go in
  the CloudKit-backed store alongside reader preferences, so a reinstall restores
  the chosen theme. `AGENTS.md` is explicit that reader settings must survive app
  updates and launches; a theme should hold to the same standard.
- Widgets read from the shared App Group store, so the resolved accent has to be
  mirrored there or the Continue Reading widget will keep the old blue. The
  widgets currently opt into full-colour accented rendering (build 62) — that
  work stays, only the colour source changes.

## Three invariants the themes do not touch

These come from decisions already recorded in `AGENTS.md`, not from taste.

1. **Reader chrome stays opaque near-black.** `DesignTokens.readerPanelFillOpacity`
   (0.82), `readerHairlineOpacity` and `readerShadowOpacity` are unchanged in
   every theme. The panels float over page artwork of unknown brightness and
   materials would sample it. A theme only changes the *tint* inside those
   panels — the scrubber fill, the filled bookmark — via the same `.tint`.
2. **Page content stays neutral.** A theme never colours a manga page or an EPUB
   body. `EPUBTheme` keeps its own four cases (`dark` / `black` / `light` /
   `sepia`); an app theme only proposes a default pairing. Kissa pairs with
   `.sepia`, Sumi with `.black`, Screentone and Clear with `.light`.
3. **Cover silhouette is fixed.** `SeriesCardMetrics.coverAspectRatio` stays 2:3
   and covers still crop to fill. Themes vary the corner radius and what sits on
   top of a cover, never its shape.

## Per-theme work, roughly ordered by cost

### Screentone
- `cardShadow()` needs an offset hard shadow — `shadow(radius: 0, x: 4, y: 4)`.
  SwiftUI's `.shadow` handles radius 0 fine.
- Halftone fill for `ProgressView` and the redacted skeletons in
  `LoadingStates.swift` needs a small `Canvas`-backed `ShapeStyle`. This is the
  only genuinely new drawing code in the set.
- Unread badge inverts to a black fill: `SeriesGrid.swift:42` currently hardcodes
  `.background(.tint, in: Capsule())` and `.foregroundStyle(.white)`.

### Spectrum
- The only theme whose accent is not constant. `.tint(Color(.accent))` moves from
  the app root in `TsundokuApp.swift` down to each `Tab` in `RootView.swift`, so
  the hue can vary per destination.
- `AppDestination` gains `var hue: Color`. The custom iPad dock already colours
  its active pill with `Color.accentColor` (`RootView.swift:366`), so it inherits
  this for free.
- Content-kind hue needs no new model data: `Series.libraryContentType` already
  distinguishes manga / comics / books and is already consulted in
  `SeriesDetailView` for the tracker menu.
- Watch the widget: it cannot know which destination is on screen, so it should
  take the Home hue.

### Sumi
- Mostly subtraction. Shadow opacities to zero, `.regularMaterial` to a solid
  `#0C0C0C` (material over true black produces a grey haze that defeats the
  point), display weight to `.light`.
- Needs the outlined badge variant, which is why `unreadBadge` returns a
  `BadgeStyle` rather than a `Color`.
- Forces `.preferredColorScheme(.dark)` and the picker marks it dark-only.

### Kissa
- `displayHeader()` switches `fontDesign` from `.rounded` to `.serif`. New York
  already ships in the EPUB reader as `EPUBFontFamily.serif`.
- Warm shadow colour instead of `.black`.
- Everything else is token values.

### Clear
- `cardSurface()` / `floatingSurface()` take the `.solid` surface style;
  `lineWidth` 1 → 2; hairline opacity `.08` → `.58`; shadows to zero.
- `minimumTarget` is the one token that changes layout. The 44-point frames are
  concentrated in `SeriesDetailView.swift` (the ellipsis menus, the sort button)
  and the two readers' chrome, where `AGENTS.md` requires 44-point hit targets be
  preserved — raising the floor to 52 satisfies that, it does not violate it.
- Worth wiring `accessibilityReduceTransparency` to fall back to this theme's
  solid surfaces for *any* selected theme. Right now a user with Reduce
  Transparency on gets a material with the blur switched off, which is not a
  design anyone chose.

## Testing

The existing suite is deterministic and policy-focused (179 tests at build 74),
which suits this well:

- Token resolution per theme × appearance, including that Sumi refuses light.
- A contrast assertion over every `(text, background)` pair each theme declares —
  this is a pure function and cheap to test, and it is the only thing standing
  between a theme and an unreadable screen.
- `AppDestination.hue` coverage for Spectrum, mirroring the existing
  `AppDockLayoutTests` pattern.
- Preference migration: an older stored preference blob with no theme key must
  decode to the current look, not reset — exactly the compatibility rule build 74
  established for `EPUBReaderPreferences`.

## Open questions

1. **Does the default change?** Every mockup assumes the current blue stays
   available as a sixth option ("Default"), unchanged, so an existing install
   sees nothing different until it opts in. Worth confirming.
2. **App icon.** Themes are more convincing with matching alternate icons
   (`setAlternateIconName`). Not included in these mockups.
3. **Does the theme drive the EPUB page theme, or only suggest it?** The pairings
   above assume "suggest, and let the reader's own setting win once touched" —
   `AGENTS.md` is firm that reader settings persist, so silently overwriting a
   saved `EPUBTheme` on app-theme change would violate that.
