# Navigation bar test — build 82

> Superseded by build 83, which retains the fixed iPad bottom app tab bar but
> restores the Library scope picker to the top navigation bar.

## Build

- Date: 2026-09-19
- Marketing version: 1.0
- Build: 82
- Branch: `nav-bar-test`
- Source commit: `97d7c1b` (`Keep iPad navigation fixed at the bottom`)
- Base: Forgejo `main` at `a5dafdc`, after the requested fast-forward merge of
  `review/app-quality-build-79`

## User-visible behavior

- iPad now uses the same native SwiftUI tab presentation as iPhone, with Home,
  Library, Downloads, and Settings together and Search as its separate tab.
- The iPad tab bar stays at the bottom instead of becoming the iPad top tab bar
  or a leading sidebar, and it does not minimize while scrolling.
- At the Library root, Series, Collections, and Readlists appear in a segmented
  bottom accessory immediately above the tab bar. The accessory disappears when
  another tab is selected or navigation leaves the Library root.
- iPhone behavior is unchanged, including its existing on-scroll tab-bar
  minimization and Library scope placement.
- The obsolete iPad top/bottom placement setting and custom navigation-order
  editor were removed with the custom dock.

## Implementation

SwiftUI's standard iPad tab adaptation does not offer a direct bottom-placement
switch. The outer iPad `TabView` therefore receives a compact horizontal size
class so it renders the iPhone tab-bar form. Each destination's inner
`NavigationStack` restores the real device size class, preserving the existing
iPad content layouts.

The iPad shell uses `.tabBarOnly` and `.tabBarMinimizeBehavior(.never)`. On iOS
26.1 and later, the Library selector uses `tabViewBottomAccessory`; the iOS 26.0
compatibility path uses a bottom safe-area inset with bar material in the same
position.

## Validation

- Focused navigation tests: 3 passed, 0 failed, 0 skipped.
- Complete suite: 208 passed, 0 failed, 1 expected credential-gated live test
  skipped.
- Generic Release simulator static analysis: succeeded without diagnostics.
- Live iPadOS 26.5 validation on the 13-inch iPad simulator confirmed:
  - the iPhone-style tab bar stays at the bottom;
  - Series, Collections, and Readlists are individually selectable in the row
    directly above it;
  - the Library accessory disappears on other tabs;
  - the tab bar remains visible after scrolling deeply in Settings.
- A temporary, in-memory Debug placeholder fixture was used only to exercise the
  Library control on the unconfigured iPad simulator. It was removed completely,
  and the final production-only build launched at onboarding.
- The local App Store export passed IPA integrity, Apple Distribution signature,
  build-number, production push/CloudKit/TestFlight/App Group entitlement,
  disabled-debug-entitlement, dSYM UUID, encryption declaration, raster-icon,
  and private-file checks for both the app and widget.

## Distribution

App Store Connect accepted internal-TestFlight-only build 82 and reported
`Upload succeeded` at 11:26 EDT on 2026-09-19. The package is processing for
TestFlight; installation availability remains pending Apple processing.

## Suggested TestFlight check

On an iPad, switch among all five tabs and scroll a long screen to confirm the
tab bar remains fixed at the bottom. In Library, select each of Series,
Collections, and Readlists, then open a catalog item and return to confirm the
accessory appears only at the Library root.
