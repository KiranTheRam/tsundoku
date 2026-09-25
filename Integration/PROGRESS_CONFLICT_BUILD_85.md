# Manga progress comparison — build 85

Branch: `codex/progress-conflict-preview`, based on `main` at `5115530` with
build 84's offline-resume and catalog-refresh commit carried forward.
Marketing version: 1.0. Build: 85.

## Changes

- Before an image reader opens, Tsundoku compares its device-local checkpoint
  with the live provider checkpoint. When the provider cannot be reached and a
  complete local package is opened, it compares against the downloaded copy's
  stored checkpoint instead.
- A mismatch presents two side-by-side cards labeled `Tsundoku` and either the
  provider name or `Downloaded copy`. Each card renders the exact candidate page
  and identifies its page number.
- Tapping either page opens an unrestricted full-book preview at that position.
  The preview uses normal reader gestures and has a Back button, but its page
  changes do not write reading history, statistics, retained checkpoints, or
  provider progress.
- Returning to the comparison preserves both original candidates. `Use Page N`
  is the only action that resolves the conflict. Choosing provider progress
  cancels the superseded local mutation. Choosing Tsundoku/downloaded progress
  creates an authoritative durable checkpoint that can move provider progress
  forward or backward even when the provider has a newer timestamp.
- Closing an unresolved comparison performs no final checkpoint write. Existing
  checkpoint behavior remains unchanged when both positions agree.

## Validation

- Focused progress-conflict, merge, coordinator, retained-resume, and regression
  coverage: 41 passed, zero failed.
- Complete simulator suite: 223 passed, zero failed, one credential-gated skip,
  Xcode 27.0 (27A266a), iOS 26.5 iPhone 17 Pro.
- Separately enabled authenticated Kavita integration: one passed, zero failed or
  skipped. Connection, catalogs, images, EPUB/resources, and forward/backward/
  read/unread progress round trips passed; the original server checkpoint was
  restored and verified.
- Generic Release simulator analysis completed successfully without diagnostics.
- Live iPhone validation rendered an actual manga page 3 beside Kavita page 2,
  opened both candidate pages, browsed in the read-only preview, returned to the
  unchanged candidates, and closed without saving. The chooser title and close
  control remain below the Dynamic Island. The temporary Debug-only mismatch
  route was removed before final validation.
- The final production-source build launched with the existing configured iPhone
  setup and launched on the onboarding-only 13-inch iPad simulator. No pages were
  advanced during the final launch checks.
- The signed archive and local App Store export passed IPA integrity, Apple
  Distribution app/widget signatures, build number 85, marketing version 1.0,
  iOS 26.0 minimum version, dSYM UUID matching, production push and CloudKit,
  TestFlight and App Group entitlements, disabled debug entitlement, encryption
  declaration, raster icons, and private-file/credential checks.
- Evidence: XcodeBuildMCP result bundles under
  `~/Library/Developer/XcodeBuildMCP/workspaces/tsundoku-af8b43edf596/`,
  `/tmp/tsundoku85-archive.log`, `/tmp/tsundoku85-export-local.log`,
  `Build/Tsundoku-85.xcarchive`, and `Build/Tsundoku-85-local-export`.
- Credentials were supplied privately to the live test runner and were never
  committed or added to archive inputs.

## Distribution

App Store Connect accepted internal-only build 85 and reported `Upload succeeded`
at 20:37 EDT on 2026-09-24. The package is processing for TestFlight. Upload
evidence: `/tmp/tsundoku85-upload.log`.
