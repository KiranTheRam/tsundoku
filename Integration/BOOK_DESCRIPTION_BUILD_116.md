# Readable catalog descriptions — build 116

Version 1.1/build 116 on `codex/readable-book-descriptions`, based on build 115
(`98608d0`).

Kavita can store book descriptions as HTML fragments. Series detail previously
passed that raw summary to SwiftUI `Text`, exposing `<div>`, `<p>` and other tags.

Descriptions now display as plain text. Paragraphs and block boundaries remain
separated, `<br>` becomes a line break, inline markup keeps its text, and named
and numeric HTML entities decode once. Plain descriptions retain their original
line breaks and comparison characters. The same conversion covers reading-list
summaries and Komga descriptions. Conversion happens at display time, so existing
cached descriptions are fixed without refreshing, migrating, or modifying the
provider's original metadata.

The system libxml2 HTML parser handles fragments and malformed HTML; no third-
party package or WebView is added. Network access is disabled in the parser.
Script/style/head and embedded non-content elements are omitted; images and
links never trigger a resource request through this conversion.

## Validation

Six regression tests cover the reported wrapper, readable paragraph/list/table
boundaries and inline text, named/numeric entities and Unicode, plain prose,
malformed fragments and quoted attributes, and hidden/non-content HTML.
The initial full run caught and led to fixing literal comparison loss when
plain prose also contained entities. A preliminary rerun used the earlier
compiled source and also encountered the documented offscreen WebKit timing
failure. With the final fix, all six new tests and that WebKit test passed in
an isolated seven-test run.

A separate generated UI project replaces only the app entry point with an
in-memory fixture. Production source contains no fixture route. The populated
series screen uses the reported book title and representative HTML with two
paragraphs, emphasis, an entity and a line break. iPad assertions and screenshot
inspection passed on both iPhone and iPad.

Final production-source iPhone suite: **445 passed, zero failures, two expected
credential-gated skips** (the parameterized test adds one passing execution).
Release simulator analysis completed without diagnostics. Final signed Debug
apps launched at Add Server on both preserved simulators.

The signed archive and separate App Store export passed IPA integrity, Apple
Distribution app/widget signatures, matching version/build and dSYM UUIDs,
production push/CloudKit/TestFlight/App Group entitlements, disabled debug
entitlement, raster icons, encryption declaration, private-file checks and
absence of fixture entry points. Export options allow external TestFlight
testing.

[Fixed description on iPhone](Descriptions116/iphone.png) ·
[Fixed description on iPad](Descriptions116/ipad.png)

No live provider reading progress, tracker entries or credentials were changed.
No simulator was erased.

App Store Connect reported **Upload succeeded** at **15:40:46 EDT on October 22,
2026** for version 1.1/build 116 and began processing it. TestFlight installation
availability is unverified. No public App Store release was performed.
