# Code review — 22 September 2026

Reviewed clean `main` at `5115530`, build 83. This is a review, not a release: no production changes, build-number increment, signing, or TestFlight upload. Temporary reproduction tests were removed after execution.

## Findings, ordered by impact

### 1. P1 — Opening an image book from Downloads can rewind acknowledged progress

**Sources:** `Tsundoku/UI/DownloadsView.swift:87`, `Tsundoku/Reader/ReaderScreen.swift:279`, `Tsundoku/Reader/ReaderScreen.swift:321`.

Downloads opens the `Book` serialized into the download record. The image reader returns before fetching live progress whenever `opensDownloadedPackage` is true. It then supplies that old book's `readPage` as authoritative remote progress to `ReaderResumePosition`. Download metadata is not updated when reading progress is acknowledged.

Reproduce: download a book while on page 3, later read to page 20 and let synchronization finish, then open it from Downloads. With no pending checkpoint remaining, the saved page 3 wins over page-20 history, even while connected. Closing the reader generates a new checkpoint at that incorrect position, so the error can propagate back to the server.

**Evidence:** traced the complete Downloads → image-reader → resume-policy path. A simulator test confirmed the policy selects zero-based page 2 with snapshot page 3, newer history page 20, and no pending mutation. The full UI sequence was not automated.

**Fix:** distinguish fresh provider progress from download metadata. Fetch live progress when connected, with a durable local checkpoint fallback when unavailable. Retain acknowledged positions locally rather than relying on the pending queue.

### 2. P1 — Changed image books can display pages from an obsolete download

**Source:** `Tsundoku/Services/PageLoader.swift:85`.

Network and memory cache identities include the book revision, but downloaded pages are located only by server/book/page. Any existing downloaded file is accepted before consulting the current server, without comparing the package revision. The stale bytes are then inserted into the cache under the current revision.

Reproduce: download a book, replace its source file on the server while retaining the same book identity, refresh the catalog, and open the updated book. Existing downloaded page indexes still supply the old artwork, potentially mixed with new pages if the replacement has more pages.

**Evidence:** a temporary simulator test wrote old bytes into the download path and requested a book with a current revision. `PageLoader.data` returned the old bytes without a client. Download-start replacement checks do not protect normal reader opens.

**Fix:** validate persisted package revision before using downloaded bytes or manifests for a current book; preserve explicitly opened offline packages as coherent snapshots.

### 3. P2 — Downloaded EPUBs lose their exact offline resume location after synchronization

**Sources:** `Tsundoku/Reader/EPUBReaderScreen.swift:547`, `Tsundoku/Reader/EPUBReaderScreen.swift:560`, `Tsundoku/Persistence/PersistentModels.swift:88`, `Tsundoku/Services/ProgressCoordinator.swift:295`.

The EPUB reader obtains its XPath exclusively from live progress or a pending checkpoint. Successful synchronization deletes the pending checkpoint. History stores a section number but no XPath. Once the server is unavailable, a previously synchronized downloaded EPUB can recover the section but not its position inside that section, reopening at its start.

**Evidence:** code-path finding; the connected live EPUB test passes but does not cover acknowledged progress followed by an offline reopen.

**Fix:** persist the last known XPath and its timestamp independently of the outbound queue, and use it only when live progress is unavailable. Add a connected-read → acknowledged-sync → offline-reopen test.

### 4. P2 — Changing “Downloads on Wi-Fi only” does not update the existing session

**Sources:** `Tsundoku/Services/DownloadManager.swift:186`, `Tsundoku/UI/SettingsView.swift:140`.

The toggle writes UserDefaults, but cellular policy is read only once when the lazy background URLSession is created. There is no setting-change handler and enqueued requests do not apply the current preference. After visiting Downloads or starting a transfer, enabling Wi-Fi-only leaves subsequent downloads using the original cellular policy. Disabling it can likewise leave cellular downloads blocked.

**Evidence:** all readers/writers of `downloadsWiFiOnly` and `allowsCellularAccess` were inspected. Physical cellular behavior was not tested in Simulator.

**Fix:** apply the current policy to new requests and deliberately reconcile existing background tasks/session configuration without losing their durable descriptors. Validate changes in both directions on a physical device.

### 5. P2 — Library refresh does not refresh Collections or Readlists

**Sources:** `Tsundoku/UI/LibraryView.swift:219`, `Tsundoku/UI/CatalogListsView.swift:49`, `Tsundoku/UI/CatalogListsView.swift:188`.

Both pull-to-refresh and the refresh button clear artwork and reload libraries, then reload catalog items only for the Series scope. Collections and Readlists fetch from tasks keyed by server/client/library identity. A refresh with unchanged identities does not restart those tasks, so new, renamed, or removed server lists remain stale despite the apparent successful refresh.

**Evidence:** static call and task-identity tracing; no UI mutation of the user's server lists was performed.

**Fix:** forward an explicit refresh revision/action to the active catalog scope while retaining visible results during the request.

### 6. P2 — Search silently hides matches beyond its first result page

**Sources:** `Tsundoku/UI/SearchView.swift:90`, `Tsundoku/UI/SearchView.swift:42`, `Tsundoku/Networking/KavitaClient.swift:650`.

Search fetches only page zero with a size of 100, discards pagination metadata, and renders a grid without load-more. Komga matches beyond 100 therefore cannot be reached. Kavita additionally truncates returned IDs to `pageSize` and labels the truncated result as a complete single page.

**Evidence:** code finding. A read-only broad search against the current Kavita server returned 15 matches, so that account/query did not reproduce the >100 condition. Provider-side search limits may further constrain Kavita results.

**Fix:** retain and consume Komga pagination; give Kavita results honest pagination over returned IDs, or expose the server's result limit and a refinement prompt.

## Optimization opportunities

These are evidenced sources of unnecessary work, not measured frame-rate improvements.

1. **EPUB download completion repeatedly scans the entire package on the main actor.** `DownloadManager.updateEPUBRecord` (`:768`) calls `DownloadPaths.packageSize` after every spine/resource completion. That helper recursively enumerates files and reads metadata (`PageLoader.swift:509`). Across N resource arrivals, repeated scans approach quadratic work and compete with UI rendering. Track byte deltas as image downloads already do, with a final/recovery reconciliation; move parsing and filesystem enumeration off the main actor.
2. **Series detail observes downloads for the whole server.** `SeriesDetailView.swift:34` queries all downloads for the server and reduces them into a dictionary during `body` (`:43`). Download updates elsewhere on the server can trigger unnecessary fetch/observation/render work. Scope records to the displayed series using persisted series identity, and keep state updates local to affected rows.
3. **Library cache filtering happens after fetching all server records.** `LibraryView.cachedSeries` fetches every cached series for a server before filtering by library in Swift. Include library identity in the SwiftData predicate when selected, reducing materialization and main-actor work for large catalogs. Measure with a representative large cache before adding broader caching machinery.

## Validation

- Xcode 27.0 (`27A266a`), iOS 26.5 iPhone 17 Pro simulator `01462DD3-FC6E-442E-A27D-4FDC23075B13`.
- Baseline complete test suite: **208 passed, 0 failed, 1 credential-gated skip**.
- Separately enabled live Kavita integration test: **1 passed, 0 failed, 0 skipped**. Covered connection/version, libraries, catalog, search, covers, manga and comic image decoding, collections/readlists where present, EPUB content/TOC/resources, and forward/backward/read/unread progress round trips. The test restored and verified the selected EPUB's original completion flag, position, and XPath. Server activity timestamps may reflect testing.
- Focused review suite including two temporary reproduction probes: **13 passed, 0 failed**. The probes assert the observed erroneous behavior; they are evidence, not regression tests proving a fix. Their temporary source edits were restored.
- Credential values were not printed or committed. The credential file was copied only into the local test bundle for the live run and removed afterward; it was never added to the project or archive inputs.
- Local evidence: `/tmp/Tsundoku-review-20260922.xcresult`, `/tmp/Tsundoku-review-live-20260922.xcresult`, `/tmp/Tsundoku-review-repro-20260922.xcresult`. Temporary probe source: `/tmp/tsundoku-review-reproductions.swift`.

## Limits

This was a code review with simulator-hosted automated tests and live provider integration, not an exhaustive UI walkthrough or a claim that every feature works. No new iPad layout validation or Instruments profiling was performed. Physical-device cellular/background relaunch, prolonged offline reading, cross-device CloudKit/Keychain timing, live AniList/MAL synchronization, and representative PDF content remain unverified. No changes were pushed or uploaded.
