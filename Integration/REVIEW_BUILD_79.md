# Build 79 application review

Reviewed from Forgejo `main` at `a5e0b3d` on 2026-09-16.
Changes live on `review/app-quality-build-79`; do not merge this branch without
Ram's instruction. Version 1.0, build 79.

## Fixes

- **Incomplete catalogs:** series details and readlists previously consumed only
  the first 200 books; collections and collection contents stopped at 100.
  Follow provider pagination through the final page, preserving order and
  rejecting repeated/invalid pages. Kavita's already-complete series, collection,
  and readlist responses are consumed once instead of repeatedly fetching local
  slices. Catalog refreshes reject superseded responses.
- **Invalid downloads:** background transfers previously treated HTTP error
  bodies as successful files. Validate HTTP responses before saving them.
  Cancellation during removal/replacement no longer becomes a download error.
  Newly created tasks carry a content revision, so callbacks from an older
  package cannot write into or fail its replacement. Legacy tasks remain readable.
- **Download continuity:** completion callbacks retain the paused state, duplicate
  resource detection compares decoded task identity rather than JSON byte order,
  repeated starts avoid existing image tasks, and resumed EPUBs enqueue missing
  resources discovered while paused. Re-requesting a complete EPUB reconciles its
  completed state. Resume metadata can come from the download itself.
- **Cover performance and offline behavior:** cache and share decoded thumbnails
  across cards and destinations, with bounded byte/count limits. Disk-cached
  covers remain usable without a connected client. Manual refresh invalidates
  old requests without allowing their completion to remove a replacement task.
- **Reader memory pressure:** manga and EPUB requests already running during a
  memory purge may finish for their callers, but do not refill the purged cache.
- **Tracker selection race:** changing the tracker service/query or closing the
  sheet invalidates the old search. Late results/errors cannot replace the new
  service's results or enable a link to a media ID from the wrong service.
  Tracker preview queries only the current series' cached books.
- **UI and repeated work:** series headers stack at accessibility text sizes;
  book metadata wraps and calls EPUB units “sections.” Readlist details have
  loading and empty states plus pull-to-refresh. Series rows reuse canonical
  book order, and Continue Reading selection uses a single pass with the same
  deterministic tie-breaking rules.

## Validation

- Baseline: 189 passed, zero failures, one credential-gated skip.
- Final suite: 202 passed, zero failures, one credential-gated skip, Xcode 27.0
  (27A266a), iOS 26.5 iPhone 17 Pro simulator. Thirteen new tests cover provider
  pagination beyond 200 books, cancellation/malformed pagination, tracker
  races, download response validation, legacy task identity, stale package
  callbacks, paused completion, cover reuse/refresh/offline loading, and EPUB
  memory purge behavior.
- One existing offscreen WebKit restoration test failed once in an intermediate
  run; it passed in isolation and subsequent full runs without a product/test
  change. Record this as intermittent rather than hiding the failed run.
- Generic Release simulator analysis completed without diagnostics.
- Signed Debug build installed and launched on iPhone 17 Pro and 13-inch iPad.
  Live iPhone checks covered Home covers, series details, EPUB metadata, the
  largest accessibility text size, Library, and the server's empty readlists.
  Text size was restored to Large. No reader page or provider checkpoint was
  changed. The iPad still has no configured server, so its live catalog/reader
  checks remain unavailable; onboarding launch/rendering succeeded.
- Tests and logs are retained locally under `Build/review-79` (ignored by Git).

## Limits

Physical-device background relaunch/pause timing and long reading sessions need
TestFlight validation. AniList/MAL end-to-end writes remain deliberately untested.
These optimizations remove known repeated work; this review does not claim a
measured frame-rate or launch-time improvement on physical hardware.

## Distribution

Archive: `Build/Tsundoku-79.xcarchive`. The separate App Store export passed IPA
integrity, Apple Distribution app/widget signatures, matching build and dSYM UUIDs,
production push/CloudKit, TestFlight and App Group entitlements, disabled debug
entitlement, encryption declaration, private-file and raster-icon checks.
App Store Connect reported "Upload succeeded" at 15:16 EDT on 2026-09-16;
the package is processing for TestFlight. Installation availability is pending
Apple. Both the implementation and this record are pushed to the review branch;
Forgejo `main` remains at `a5e0b3d`.
