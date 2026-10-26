# Stable parallel downloads — build 114

Baseline: Forgejo `main` at `9ff7c86` (version 1.1/build 113).
Branch: `codex/stable-parallel-downloads`.

## Behavior

- Downloads use a durable enqueue timestamp instead of the progress-update
  timestamp. Active books appear first, followed by queued books, paused/failed
  books, and completed books. Each group keeps its saved FIFO order with a
  deterministic identity tie-breaker. Page completions do not reorder rows.
  Existing records receive a one-time enqueue-date migration.
- Settings → Storage → Parallel downloads accepts 1–6 simultaneous books,
  defaulting to 3. The device-local preference survives launch/update. Raising
  the limit fills available slots; lowering it retains the oldest active books
  and queues the remainder without deleting their downloaded data.
- Single-book, selection, and Download unread books actions persist their queue
  records before provider preparation. Independent admitted-book workers fetch
  image manifests or EPUB metadata concurrently, so a slow first book does not
  delay preparation of the next admitted book.
- Each admitted book submits only a bounded window of page/spine/resource
  transfers, sharing the existing six-connection background URLSession budget.
  The first book cannot submit hundreds of transfers ahead of the next book.
  Completion replenishes that book's window and admits the next waiting book
  when a slot becomes free. There is no app-imposed startup timer.
- Pause, failure, removal, completion, and limit changes all reconcile the queue.
  Resume and failed-download recovery join the queue. Late callbacks preserve
  queued/paused states and reject replaced package revisions.
- Queue records, owned book metadata, package manifests and native task
  descriptors restore across launches. Saved-server credentials can rebuild a
  download client without switching the selected server or starting tracker
  work. URLSession event handling waits for replacement transfers to be
  submitted before acknowledging the event to iOS.

## Validation

- Final production-source iPhone suite: **431 passed, zero failed, two expected
  credential-gated skips**; one parameterized test adds a passing execution.
  The documented offscreen WebKit restoration timing test first failed, then
  passed alone and in the complete rerun without an EPUB change. An earlier
  final-suite attempt was interrupted after the simulator launched its host
  without loading XCTest; the completed rerun used serial test execution with
  diagnostic collection disabled.
- Twelve new queue tests exercise stable sorting, immediate queue persistence,
  slow-first-book preparation, slot replenishment, pause/resume, limit changes,
  failure/removal/retry, queued late callbacks, enqueue-date migration/relaunch,
  saved-server client restoration, removal during preparation, and EPUB resource
  completion including replacement of an old completed revision.
- Two populated UI scenarios passed on iPhone and iPad: row positions remain
  stable as counters/timestamps update; queued content is visible; Settings can
  select and save the limit. The iPad additionally passed an explicit simulator
  Accessibility XXXL run after the launch-only size override proved ineffective;
  its system text size was restored to Large. iPhone XXXL also passed.
- UI checks use synthetic in-memory data and temporary test-only app/manager
  sources in ignored Build files. None of those routes or fixture sources are
  included in the production project or distribution archive. An initial iPad
  harness incorrectly used adaptive top tabs; its shell was corrected to the
  app's native bottom-tab configuration before the passing run.
- No live content-server reading checkpoint or tracker entry was changed.
  Controlled transport tests demonstrate independent scheduling; they do not
  measure live Kavita throughput. Sustained physical-device background/relaunch
  behavior and provider-side extraction/latency still need TestFlight testing.

Final-source signed Debug apps launched at Add Server on both preserved
simulators. Release simulator analysis completed without diagnostics.
The signed archive and separate local App Store export passed ZIP integrity,
Apple Distribution app/widget signatures, production push/CloudKit/TestFlight/
App Group entitlements, disabled debug entitlement, version/build and dSYM
UUID matching, raster icons, encryption declaration and private-file checks.
Fixture shell names and launch arguments are absent from the executable.
Export options omit `testFlightInternalTestingOnly` for external testing.

App Store Connect reported **Upload succeeded** at **16:47:25 EDT on
October 19, 2026** for version 1.1/build 114 and began processing it.
Tester availability is unverified. No public App Store release was performed.

## Screenshots

| Device | Downloads during progress | Parallel-download setting |
| --- | --- | --- |
| iPhone | [Stable order](Downloads114/phone-downloads-progress-stable.png) | [Six books](Downloads114/phone-settings-six.png) |
| iPad | [Stable order](Downloads114/ipad-downloads-progress-stable.png) | [Six books](Downloads114/ipad-settings-six.png) |
