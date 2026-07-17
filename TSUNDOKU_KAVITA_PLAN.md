# Tsundoku: Kavita and EPUB Support

## Summary and viability

Kavita support is viable with close feature parity. It is a substantial provider abstraction plus a separate EPUB reader, not a small endpoint swap.

Kavita provides libraries, series, chapters, page images, PDF extraction, covers, search, collections, reading lists, adjacent chapters, downloads, and timestamped progress. It also exposes EPUB spine items as prepared HTML with resources and a table of contents. The latest stable release is the security hotfix [Kavita 0.9.0.2](https://github.com/Kareadita/Kavita/releases/tag/v0.9.0.2), which will be the minimum supported version.

Use Kavita's REST API rather than OPDS. Kavita itself recommends the API for richer clients, while OPDS has limited metadata and inconsistent progress capabilities. Authentication will use a user-created Auth Key in `x-api-key`, as documented by the [Kavita API guide](https://wiki.kavitareader.com/guides/api/) and [OPDS/external-reader guide](https://wiki.kavitareader.com/guides/features/opds/). No Kavita plugin or Kavita+ subscription is required.

| Tsundoku capability | Kavita implementation |
|---|---|
| Libraries and catalog | Library and filtered Series APIs |
| Komga "book" equivalent | Kavita chapter, with volume/library context retained |
| Image/archive reading | Reader image and dimension endpoints |
| PDF reading | Server-rendered page images with PDF extraction enabled |
| EPUB reading | Book info, TOC, prepared HTML pages, and resource endpoints |
| Progress and resume | Reader progress with timestamp, page index, and EPUB locator |
| Collections/read lists | Native Kavita Collection and ReadingList APIs |
| Offline downloads | Existing page packages plus rendered EPUB packages |

## Core architecture and data changes

- Introduce `ServerKind` (`komga`, `kavita`), rename the domain profile to `ServerProfile`, and add a provider field to `ServerProfileRecord`. Existing records decode and migrate as Komga without changing their IDs.
- Replace direct `KomgaClient` dependencies with a `ServerClient` enum facade wrapping the existing `KomgaClient` actor or a new `KavitaClient` actor. The facade exposes catalog, artwork, reader-content, progress, list, search, adjacency, and authenticated-download operations plus provider capabilities.
- Keep all provider-specific paths and page-number rules inside their clients. `PageLoader`, `PosterCache`, `DownloadManager`, readers, views, and `ProgressCoordinator` will request provider-neutral operations rather than constructing Komga URLs.
- Add provider-neutral `CatalogCollection` and `CatalogReadingList` types using an `itemCount` instead of Komga-specific ID arrays.
- Extend `Book` with `BookContentKind`, a durable remote context containing series/volume/library/chapter IDs, and a generic content revision for download invalidation.
- Extend `ReadingCheckpoint` with the remote context and optional EPUB locator. Preserve the existing normalized one-based position internally and use backward-compatible decoding for old pending checkpoints and cached catalog payloads.
- Add a normalized `RemoteProgress` result containing position, completion, server modification time, and optional EPUB locator. Keep the existing timestamp-based conflict rules and explicit regressions.
- Rename tracker acknowledgement and toast plumbing from Komga-specific to server-neutral wording; tracker updates still occur only after the active content server accepts progress.

## Kavita provider and feature parity

### Connection flow

- Add a provider picker to the server form.
- For Kavita, accept a base URL and Auth Key, with convenience parsing when the user pastes a full Kavita OPDS URL.
- Validate `/api/Plugin/version`, reject versions below 0.9.0.2, load `/api/Account`, and check `/api/Plugin/authkey-expires`.
- Store the Auth Key in a synchronizable Kavita-specific Keychain entry. Never log it or persist it in SwiftData.
- Send a stable installation-specific `X-Device-Id` and a Tsundoku iOS user agent so Kavita can attribute reading sessions correctly.

### Catalog mapping

Use the [Kavita 0.9 API definition](https://raw.githubusercontent.com/Kareadita/Kavita/v0.9.0.2/openapi.json) as the wire-format source of truth.

- Fetch libraries from `Library/libraries`.
- Fetch series through `Series/all-v2`, converting Tsundoku's zero-based pagination to Kavita's one-based `PageNumber`. Apply library filtering with `SeriesFilterField.Libraries`, equality comparison, and sort by `SortName`.
- Hydrate series details and metadata in parallel without N+1 requests on catalog grids.
- Flatten Kavita volumes, chapters, storyline chapters, and specials into unique ordered Tsundoku books using chapter `sortOrder`.
- Map archive/image chapters to the existing image reader, PDFs to the same reader with extraction enabled, and EPUB chapters to the new EPUB reader.
- Map Manga libraries to RTL as the initial image-reader default; Comic, Image, Book, and Light Novel libraries default to LTR. Saved Tsundoku reader preferences still take precedence.
- Implement recent updates by deduplicating `recently-updated-series` results and hydrating them through `series-by-ids`.
- Implement search through `Search/search`, followed by series hydration for complete cards.
- Implement collections through `Collection` and `Series/series-by-collection`.
- Implement reading lists through `ReadingList/all` and `ReadingList/items`.
- Kavita collections and reading lists are server-wide rather than cleanly library-scoped. In those scopes, show "All Libraries" with an explanatory label instead of implying the selected library filters them.

### Image and PDF reading

- Build manifests from `Reader/chapter-info?includeDimensions=true`.
- Stream pages from `Reader/image`; add `extractPdf=true` for PDF chapters.
- Build covers from `Image/series-cover`.
- Use `Reader/next-chapter` and `prev-chapter`; use the corresponding ReadingList endpoints when launched from a reading list.
- Add a provider-neutral `ReaderSequence` so next/previous navigation retains series versus reading-list context.

### Progress

- Convert Kavita's raw zero-based page index to Tsundoku's normalized one-based position. Kavita completion is represented by `pageNum == pageCount`.
- Send ordinary and backward checkpoints directly to `Reader/progress`; Kavita does not require Komga's delete-then-rewrite regression sequence.
- Use `Reader/mark-chapter-read` for manual Mark Read and raw page zero for Mark Unread.
- Preserve silent in-reader writes, two-second debounce, durable retries, final-exit toast, manual-action toasts, and newest-timestamp-wins behavior.
- Include the Kavita `bookScrollId` for EPUB progress so Kavita's web reader and Tsundoku can resume at the same paragraph.

## EPUB reader and offline support

Kavita's [Book controller](https://github.com/Kareadita/Kavita/blob/v0.9.0.2/Kavita.Server/Controllers/BookController.cs) supplies prepared EPUB HTML, resource URLs, and TOC mappings, allowing a reader without introducing a third-party EPUB engine.

### EPUB reader

- Add a dedicated `EPUBReaderScreen` backed by an ephemeral `WKWebView`.
- Fetch book info, TOC, current progress, and individual spine pages through the Kavita Book API.
- Wrap returned content in a controlled `.book-content` document and apply Tsundoku-owned typography and theme CSS.
- Block arbitrary navigation, external schemes, popups, and untrusted script execution. Open approved external HTTP links through the system browser only after an explicit tap.
- Use Kavita-compatible `//body/...` XPath locators so progress remains interoperable with Kavita's own reader.
- Restore the locator only after layout stabilizes; this initial positioning must not write progress.
- Detect the element nearest the top reading line and send settled page/locator updates through the shared progress coordinator.
- Ship both paginated-column and continuous-scrolling modes, with persistent EPUB settings for theme, font family, font size, line height, margins, and mode.
- Preserve established tap behavior: far edges paginate only in paged mode, center toggles dark reader chrome, and top/bottom taps never reposition scrolling content.
- Provide a TOC sheet, current spine/percentage display, local bookmarks with precise locators, and previous/next book controls.
- Defer Kavita text highlights, annotations, shared notes, and social likes; these exceed the existing app's bookmark parity.

### Offline EPUB support

- Retain page-image packages for archives, images, and rendered PDFs.
- For EPUB, download every prepared HTML spine page, discover its rewritten image/font resources, fetch those resources through background URLSession, remove embedded authentication query values, and rewrite references to a local custom URL scheme.
- Store an EPUB package manifest, HTML, and resources under the existing protected, excluded-from-backup download directory.
- Generalize background task descriptors for image pages, EPUB HTML, and EPUB resources so interrupted downloads resume after relaunch.
- Use a non-networking local scheme handler when reading an offline EPUB and fail visibly if the package is incomplete.

## Tsundoku branding and migration safety

- Change the user-facing display name, navigation/about text, connection wording, local-network permission text, and provider-specific toast text to "Tsundoku" or the active provider.
- Keep the internal Xcode target/module and existing bundle ID, App Store Connect ID, CloudKit container, entitlements, OAuth callback scheme, Keychain service, and background-session identifiers unchanged. This preserves installed data and the TestFlight upgrade path.
- Retain the current provider-neutral open-book app icon.
- Update `AGENTS.md` to describe Tsundoku, Komga and Kavita architecture, the EPUB reader, supported server versions, progress normalization, validation results, and the new build number.

## Test and release plan

### Automated tests

- Add fixture and policy tests for existing profile migration to Komga and backward decoding of caches/checkpoints.
- Test Kavita URL/OPDS parsing, Auth Key redaction, expiry, version gating, headers, pagination, and error mapping.
- Test Kavita DTO mapping, library filters, search hydration, chapter ordering/deduplication, collections, and reading lists.
- Test raw Kavita page zero, intermediate pages, completion, first-page behavior, regressions, timestamp conflicts, and EPUB locator round-trips.
- Test provider-neutral requests in page loading, covers, background downloads, and retry isolation by server.
- Test EPUB HTML wrapping, resource rewriting, credential removal, TOC links, locator scoping, offline manifests, and incomplete-package recovery.
- Keep all existing Komga DTO, reader math, tap, preload, progress, and navigation tests passing without behavior regressions.

### Simulator verification

Verify on the documented iOS 26.5 iPhone 17 Pro and iPad mini:

- Add, activate, and remove mixed Komga and Kavita profiles.
- Verify cached catalog remains visible during refreshes.
- Exercise image, PDF, paged EPUB, scrolling EPUB, rotation, TOC, precise resume, bookmarks, and dark chrome.
- Verify compact and iPad custom navigation remain unchanged apart from provider-neutral labels.
- Interrupt and resume each download type, including a relaunch during an EPUB resource phase.

### Live validation and TestFlight

- Use a user-supplied Kavita 0.9.0.2+ Auth Key without exposing it in logs.
- Verify libraries, search, collections, reading lists, covers, archive/image/PDF/EPUB reading, downloads, adjacent navigation, forward and backward progress, manual status, and cross-client resume.
- Restore any live read state changed solely for testing.
- Run a proportionate regression pass against the existing Komga server.
- If no Kavita test credentials are available, stop at local validation and report that live Kavita parity is unverified.
- After validation, increment build 19 to build 20 in `project.yml` and the generated project, run the full unit suite, archive with existing automatic signing, verify CloudKit/notification entitlements and icon integrity, upload to internal TestFlight, and report "processing" only after the upload succeeds.

## Assumptions

- Minimum Kavita version is 0.9.0.2; compatibility shims for older releases are out of scope.
- Kavita uses Auth Key authentication only in Tsundoku v1; password login, JWT refresh, and OIDC login are out of scope.
- EPUB support is initially Kavita-specific because Komga does not expose the equivalent prepared-book API.
- EPUB includes paged and scrolling reading, TOC, bookmarks, offline use, and precise progress; server-synced highlights and annotations are deferred.
- The app remains private/internal TestFlight software and is not made publicly available.
