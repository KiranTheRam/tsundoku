# Download speeds and grouped library — build 115

Continuation of `codex/stable-parallel-downloads` and Forgejo PR #7.
Build 114 baseline: `bbba400`. Version 1.1/build 115.

## User-visible behavior

- Each actively downloading book shows its current payload throughput in Mbps.
  The storage summary at the top of Downloads also shows the sum of the active
  book rates, including while the queue is collapsed.
- A native Download queue disclosure starts expanded and contains downloading,
  queued, paused and failed items in their existing stable order.
- Completed books move into a separate Downloaded section. Each series starts
  collapsed, showing its title, downloaded-book count and stored size. Expanding
  it reveals its downloaded books in numeric/natural reading order.
- Series identity includes the content server and provider series ID. Equal
  display titles from different servers or series remain separate groups.
  Legacy records without owned metadata use server/title grouping and natural
  book-title ordering.
- Downloaded books retain full-row opening, context-menu removal and swipe
  deletion. The toolbar can still remove all completed books. Queue controls,
  transfer scheduling, offline metadata and reader presentation are preserved.
- Collapse state belongs to the screen and stays independent for the queue and
  each series. New completions update a group's count without expanding it.

## Measurement and update behavior

The native download delegate accumulates positive `bytesWritten` deltas across
all image pages, EPUB sections and resources for a book, using server-scoped
book identities. Unknown content lengths and large cumulative totals do not
change this calculation. See Apple's [download progress callback documentation](https://developer.apple.com/documentation/foundation/urlsessiondownloaddelegate/urlsession(_:downloadtask:didwritedata:totalbyteswritten:totalbytesexpectedtowrite:)).

The visible, foreground Downloads screen drains those counters about once per
second and uses actual monotonic elapsed time. Mbps = received bytes × 8 /
1,000,000 / elapsed seconds. Rates are displayed to one decimal place. A sample
with no bytes shows zero; queued, paused, failed and completed books are excluded
from active-rate samples. Returning to the screen starts a fresh baseline and
cancellation/backgrounding clears the displayed rates.

Byte callbacks accumulate under a lock, without per-callback main-actor work,
SwiftData saves, file-size walks, or changes to queue timestamps. Speed
observation is confined to the header and active rows. Existing background
URLSession transfers and scheduling remain intact. iOS controls the cadence of
native progress callbacks; these values describe recently observed payload
throughput, not a network-link speed test or a physical-device guarantee.

## Validation

- Eight new tests cover decimal Mbps conversion and aggregation; idle/invalid/
  paused/removed samples; delegate byte deltas across concurrent resources and
  separate servers; foreground-baseline/cancellation behavior; completed-only
  grouping, reading order, identity isolation, stable completion transitions
  and legacy records.
- Initial full iPhone production-source suite: **439 passed, zero failures,
  two expected credential-gated skips** (one parameterized test adds a passing
  execution). Final-source verification is recorded below.
- Synthetic in-memory UI scenarios exercise live per-book/combined rates,
  stable row positions, queue collapse/restore, separate collapsed series,
  numeric volume order, independent expansion and completed-book opening.
- The UI harness uses ignored app/manager fixture sources in a separate generated
  project. Production source has no fixture route. Early checks exposed inherited
  accessibility identifiers, offscreen lazy rows and a plain-button whitespace
  hit area; combined series labels, scoped identifiers and an explicit full-row
  content shape fix the actual controls. The harness reveals offscreen groups
  before interacting with them.

No live content-server checkpoint or tracker entry was changed. Physical-device
background callback cadence remains for TestFlight testing.

Final production-source iPhone tests passed **439 with zero failures and two
expected skips** after the known WebKit readiness timing test passed alone and
in the complete rerun. No EPUB code changed. Two iPhone UI scenarios passed;
iPad passed its main scenario plus an explicit system Accessibility XXXL run.
The main iPad scenario also verified deletion of one downloaded volume without
removing another volume or its series. Fixture defaults are isolated between
launches. The iPad text size was restored to Large.

Release simulator analysis completed without diagnostics. The signed archive and
separate App Store export passed ZIP integrity, Apple Distribution app/widget
signatures, production push/CloudKit/TestFlight/App Group entitlements, disabled
debug entitlement, version/build and dSYM UUID matching, raster icons, encryption
declaration and private-file checks. Fixture shell/launch strings are absent
from the production executable. External testing is enabled by export options
that omit `testFlightInternalTestingOnly`.

Final production signed Debug builds launched at Add Server on the preserved
iPhone and iPad simulators. No simulator was erased or account disconnected.

App Store Connect reported **Upload succeeded** at **17:19:40 EDT on
October 19, 2026** for version 1.1/build 115 and began processing it.
Tester availability is unverified. No public App Store release was performed.

## Screenshots

Synthetic fixtures, with generated byte samples and no live provider writes.

| Device | Active rates and collapsed series | Expanded downloaded volumes |
| --- | --- | --- |
| iPhone | [Download speeds](Downloads115/phone-speeds-series-collapsed.png) | [We Never Learn](Downloads115/phone-series-expanded.png) |
| iPad | [Download speeds](Downloads115/ipad-speeds-series-collapsed.png) | [We Never Learn](Downloads115/ipad-series-expanded.png) |

[Large text on iPhone](Downloads115/phone-xxxl-series.png) ·
[Large text on iPad](Downloads115/ipad-xxxl-series.png)
