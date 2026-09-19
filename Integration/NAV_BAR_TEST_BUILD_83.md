# Navigation bar test — build 83

## Build

- Date: 2026-09-19
- Marketing version: 1.0
- Build: 83
- Branch: `nav-bar-test`
- Source commit: `19082a7` (`Keep Library scopes in the top navigation bar`)
- Base: Forgejo `main` at `a5dafdc`, after the requested fast-forward merge of
  `review/app-quality-build-79`

## User-visible behavior

- iPad retains the same native SwiftUI bottom tab-bar presentation as iPhone,
  including Home, Library, Downloads, Settings, and the separate Search tab.
- The iPad app tab bar remains fixed at the bottom rather than adapting into a
  top tab bar or leading sidebar, and it does not minimize while scrolling.
- Library's Series, Collections, and Readlists segmented picker is restored to
  the centered top navigation-bar position on both iPhone and iPad.
- The Library picker is owned by the Library navigation stack, so it is absent
  after switching to another app tab.

## Rationale and implementation

SwiftUI does provide a native tab-view bottom-accessory API beginning in iOS
26.1. It is an accessory of the root `TabView`, however, rather than a secondary
navigation bar belonging to the Library page, and the app supports iOS 26.0.
Maintaining a separate fallback for 26.0 would therefore make this control's
behavior depend on the installed OS version.

Build 83 removes both bottom-accessory paths and gives `LibraryView` one shared
implementation for every device idiom: a segmented picker in
`ToolbarItem(placement: .principal)`. The iPad shell continues to use
`.tabBarOnly`, `.tabBarMinimizeBehavior(.never)`, and its compact outer
`TabView` presentation, while each destination restores the real iPad size
class for its content layout.

## Validation

- Focused navigation tests: 3 passed, 0 failed, 0 skipped.
- Complete suite: 208 passed, 0 failed, 1 expected credential-gated live test
  skipped.
- Generic Release simulator static analysis: succeeded without diagnostics.
- Live iPadOS 26.5 validation on the 13-inch iPad simulator confirmed:
  - the Series, Collections, and Readlists picker is centered at the top;
  - all three Library scopes are individually selectable and update content;
  - the app tab bar stays fixed at the bottom;
  - the Library picker disappears after switching to Settings.
- A temporary Debug-only launch route was used only to exercise Library on the
  unconfigured iPad simulator. It was removed completely, and the final
  production-source build launched at onboarding.
- The local App Store export passed IPA integrity, Apple Distribution signature,
  build-number, production push/CloudKit/TestFlight/App Group entitlement,
  disabled-debug-entitlement, dSYM UUID, encryption declaration, raster-icon,
  and private-file checks for both the app and widget.

## Distribution

App Store Connect accepted internal-TestFlight-only build 83 and reported
`Upload succeeded` at 11:45 EDT on 2026-09-19. The package is processing for
TestFlight; installation availability remains pending Apple processing.

## Post-upload source cleanup

Before opening the merge proposal, the branch removed the remaining unused
custom-dock scaffolding: the dock-specific theme radius, redundant adaptive shell
wrapper, destination metadata formerly used for custom button ordering, and the
old dock/preferences test names. The cleanup does not change the native tab bar
or Library picker behavior. All 3 focused navigation tests and the complete
suite still pass: 208 passed, 0 failed, and 1 credential-gated test skipped.

This source-only cleanup retains build number 83 and was not uploaded as another
TestFlight package; the accepted build 83 binary predates it but has the same
user-visible navigation behavior.

## Suggested TestFlight check

On an iPad, open Library and select Series, Collections, and Readlists from the
centered top picker. Switch among all five app tabs and scroll a long screen to
confirm the main tab bar remains fixed at the bottom and the Library picker does
not appear on other tabs.
