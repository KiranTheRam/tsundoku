# Offline resume and catalog refresh — build 84

Branch: `fix/offline-resume-build-84`, based on `main` at `5115530`.
Marketing version: 1.0. Build: 84.

## Changes

Addresses findings 1, 2, 3, and 5 in `CODE_REVIEW_2026-09-22.md`:

- Downloaded image books use a fresh provider checkpoint when available. Their old download-time `Book.readPage` is never treated as live progress. Offline resume uses the pending checkpoint, retained checkpoint, or history fallback.
- A device-local SwiftData resume record retains page/section and EPUB XPath independently of the outbound mutation queue. Successful synchronization no longer removes the only local XPath. Live server progress remains authoritative (including Mark Unread), newer pending mutations still win, and manual book/series status changes reconcile retained checkpoints. Device reset removes these local records.
- Image download packages carry an atomic revision sidecar. Existing packages are upgraded using their persisted download record's revision. Readers reject unknown/mismatched download revisions rather than caching old bytes under a new revision. Opening Downloads keeps a coherent local package; regular catalog opens detect changed metadata and fetch the updated manifest/pages.
- Complete local packages use a two-second cancellable progress/metadata lookup before falling back offline. Initial image-reader positioning is selected before installing its UIKit controller, avoiding late restore changes during reading.
- Library's refresh button and pull-to-refresh trigger a new request for Collections and Readlists. Same-source results remain visible while refreshing.

The Wi-Fi-only preference and search-pagination findings are outside this build's requested scope.

## Validation

- Complete final simulator suite: 214 passed, zero failed, one credential-gated skip, Xcode 27.0 (27A266a), iOS 26.5 iPhone 17 Pro.
- New coverage verifies retained EPUB XPath after successful acknowledgement, manual Mark Unread clearing that XPath, persistent-store reopen and device reset, history fallback versus live unread state, consistent page/locator selection, mismatched downloaded-byte rejection, legacy package migration, and catalog refresh task identity.
- One complete run encountered the previously documented offscreen WebKit restoration test failure. It passed alone and in the subsequent complete run without a code change.
- Generic Release simulator analysis completed successfully without diagnostics.
- Signed iPhone launch retained existing setup. Live Collections refresh retained the existing collection row; Readlists refresh refetched and returned the server's empty state. Manga Volume 11 opened at page 197 of 197, matching Kavita's pre-existing completed checkpoint. No pages were turned.
- Signed iPadOS 26.5 build launched successfully at onboarding. The iPad simulator has no configured content server, so its live catalog/reader checks remain outstanding; navigation layout is unchanged.
- Final authenticated live Kavita integration: one passed, zero failed/skipped. Connection, catalogs, images, EPUB/resources, and progress round trips passed, including acknowledged-checkpoint offline resume. The tested EPUB's original position, XPath, and completion were restored and verified. An intermediate rerun skipped because the selected test product lacked credentials; the final run supplied them privately through the test runner environment.
- Local App Store export passed IPA integrity, Apple Distribution signatures for app/widget, build numbers, dSYM UUID matching, production push/CloudKit, TestFlight and App Group entitlements, disabled debug entitlement, encryption declaration, raster icons, and private-file/credential checks.
- Evidence: `/tmp/Tsundoku-build84-release-final.xcresult`, `/tmp/Tsundoku-build84-live-authenticated.xcresult`, `/tmp/tsundoku84-final-analyze.log`, `Build/Tsundoku-84.xcarchive`, and `Build/Tsundoku-84-local-export`.
- Credentials were never committed or added to archive inputs. Temporary test-bundle credential copies were removed.

## Distribution

Build 84 is archived and its local App Store export is verified. App Store Connect accepted the internal-only TestFlight upload and reported "Upload succeeded" at 07:34 EDT on 2026-09-23. The uploaded package is processing; installation availability is pending Apple. Upload evidence: `/tmp/tsundoku84-upload.log`.
