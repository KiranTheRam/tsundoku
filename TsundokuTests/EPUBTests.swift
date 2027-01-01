import Foundation
import UIKit
import WebKit
import XCTest
@testable import Tsundoku

final class EPUBTests: XCTestCase {
    /// WebKit's first load can take tens of seconds on a busy CI runner. A
    /// passing test stops waiting as soon as the page loads.
    static let webViewLoadTimeout: TimeInterval = 30

    static func describe(_ messages: some Sequence<[String: Any]>) -> String {
        messages.map { message in
            "p\((message["page"] as? NSNumber)?.intValue ?? -1)/\((message["pageCount"] as? NSNumber)?.intValue ?? -1)"
                + ((message["settled"] as? Bool) == true ? "s" : "")
                + ((message["userInitiated"] as? Bool) == true ? "u" : "")
        }.joined(separator: " ")
    }

    /// Waits until `condition` holds, polling every 50 ms, for at most
    /// `timeout`. WebKit work in these tests competes with the parallel Swift
    /// Testing suites for the main thread, so a fixed sleep that suffices
    /// alone can be too short in a full run.
    @MainActor
    private func waitUntil(
        timeout: Duration = .seconds(10), _ condition: () async throws -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while try await !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    func testEPUBAppDefaultsResetEveryReaderOption() {
        let defaults = EPUBReaderPreferences.appDefault

        XCTAssertEqual(defaults.mode, .paged)
        XCTAssertTrue(defaults.twoPageLandscape)
        XCTAssertEqual(defaults.theme, .dark)
        XCTAssertEqual(defaults.fontFamily, .publisher)
        XCTAssertEqual(defaults.fontSize, 18)
        XCTAssertEqual(defaults.lineHeight, 1.55)
        XCTAssertEqual(defaults.horizontalMargin, 24)
        XCTAssertEqual(defaults.textAlignment, .publisher)
        XCTAssertEqual(defaults.paragraphStyle, .publisher)
        XCTAssertEqual(defaults.characterSpacing, 0)
        XCTAssertEqual(defaults.wordSpacing, 0)
    }

    func testOlderEPUBPreferencesPreserveExistingValuesAndDefaultNewTypographyOptions() throws {
        let data = Data(
            #"{"mode":"scrolling","theme":"sepia","fontFamily":"serif","fontSize":21,"lineHeight":1.7,"horizontalMargin":30}"#.utf8
        )

        let preferences = try JSONDecoder().decode(EPUBReaderPreferences.self, from: data)

        XCTAssertEqual(preferences.mode, .scrolling)
        XCTAssertTrue(preferences.twoPageLandscape)
        XCTAssertEqual(preferences.theme, .sepia)
        XCTAssertEqual(preferences.fontFamily, .serif)
        XCTAssertEqual(preferences.fontSize, 21)
        XCTAssertEqual(preferences.lineHeight, 1.7)
        XCTAssertEqual(preferences.horizontalMargin, 30)
        XCTAssertEqual(preferences.textAlignment, .publisher)
        XCTAssertEqual(preferences.paragraphStyle, .publisher)
        XCTAssertEqual(preferences.characterSpacing, 0)
        XCTAssertEqual(preferences.wordSpacing, 0)
    }

    func testLandscapeSpreadPreferenceSurvivesPresetAndCodableRoundTrip() throws {
        let preferences = EPUBReaderPreferences(twoPageLandscape: false, fontSize: 23)
        var settings = EPUBReaderSettings()
        settings.savePreset(named: "Single page", preferences: preferences)
        let restored = try JSONDecoder().decode(EPUBReaderSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(restored.preferences, preferences)
        XCTAssertEqual(restored.presets.first?.preferences, preferences)
        var changed = preferences
        changed.theme = .sepia
        changed.twoPageLandscape = true
        XCTAssertNil(EPUBPreferenceReloadPolicy.renderedPage(from: preferences, to: changed, currentRenderedPage: 7))
    }

    func testReadingFontFamiliesAreAvailableOnIOS() {
        for family in ["Athelas", "Charter", "Iowan Old Style", "Baskerville"] {
            XCTAssertFalse(UIFont.fontNames(forFamilyName: family).isEmpty, "Missing reading font: \(family)")
        }
    }

    func testLibronPreferenceAndBundledFaces() throws {
        let preferences = EPUBReaderPreferences(fontFamily: .libron)
        let restored = try JSONDecoder().decode(
            EPUBReaderPreferences.self,
            from: JSONEncoder().encode(preferences)
        )
        XCTAssertEqual(restored.fontFamily, .libron)

        let prepared = EPUBDocumentBuilder.prepare(
            fragment: "<p>Libron <strong>bold</strong> <em>italic</em></p>",
            preferences: preferences,
            baseURL: try XCTUnwrap(URL(string: "https://kavita.example.com"))
        )
        XCTAssertEqual(prepared.html.components(separatedBy: "@font-face").count - 1, 4)
        XCTAssertTrue(prepared.html.contains("font-family:\"Tsundoku Libron\""))
        for name in ["Regular", "Italic", "Bold", "BoldItalic"] {
            let url = try XCTUnwrap(URL(string: "tsundoku-font://bundle/Libron-\(name).woff2"))
            XCTAssertTrue(prepared.html.contains(url.absoluteString))
            XCTAssertNotNil(EPUBBundledFont.fileURL(for: url), "Missing bundled Libron \(name)")
        }
        XCTAssertNil(EPUBBundledFont.fileURL(for: URL(string: "tsundoku-font://bundle/other.woff2")!))
        XCTAssertNil(EPUBBundledFont.fileURL(for: URL(string: "tsundoku-font://bundle/Libron-Regular.woff2?file=other")!))
        XCTAssertNotNil(Bundle.main.url(forResource: "Libron-LICENSE", withExtension: "txt"))
    }

    @MainActor
    func testLibronLoadsEveryStyleInEPUBWebView() async throws {
        let prepared = EPUBDocumentBuilder.prepare(
            fragment: "<p>Regular <em>Italic</em> <strong>Bold</strong> <strong><em>Bold italic</em></strong></p>",
            preferences: EPUBReaderPreferences(fontFamily: .libron),
            baseURL: URL(string: "https://kavita.example.com")!
        )
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.setURLSchemeHandler(EPUBBundledFontSchemeHandler(), forURLScheme: "tsundoku-font")
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700), configuration: configuration)
        let loaded = expectation(description: "Libron EPUB loaded")
        let delegate = EPUBTestNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(prepared.html, baseURL: URL(string: "about:blank"))
        await fulfillment(of: [loaded], timeout: Self.webViewLoadTimeout)
        let result = try await webView.callAsyncJavaScript(
            """
            await document.fonts.ready;
            const faces = [...document.fonts].filter(face => face.family === 'Tsundoku Libron');
            return faces.length === 4 && faces.every(face => face.status === 'loaded') &&
                getComputedStyle(document.querySelector('p')).fontFamily.includes('Tsundoku Libron');
            """,
            arguments: [:],
            in: nil,
            contentWorld: .page
        ) as? Bool
        XCTAssertEqual(result, true)
    }

    func testTypographyPreferencesProduceReaderCSS() throws {
        let prepared = EPUBDocumentBuilder.prepare(
            fragment: "<p>Reading typography</p>",
            preferences: EPUBReaderPreferences(
                fontFamily: .charter,
                fontSize: 23,
                lineHeight: 1.8,
                horizontalMargin: 36,
                textAlignment: .justified,
                paragraphStyle: .indented,
                characterSpacing: 0.04,
                wordSpacing: 0.12
            ),
            baseURL: try XCTUnwrap(URL(string: "https://kavita.example.com"))
        )

        XCTAssertTrue(prepared.html.contains("font-family:Charter"))
        XCTAssertTrue(prepared.html.contains("font-size:23.0px"))
        XCTAssertTrue(prepared.html.contains("line-height:1.8"))
        XCTAssertTrue(prepared.html.contains("padding:0 36.0px!important"))
        XCTAssertTrue(prepared.html.contains("text-align:justify!important"))
        XCTAssertTrue(prepared.html.contains("text-indent:1.5em!important"))
        XCTAssertTrue(prepared.html.contains("letter-spacing:0.04em"))
        XCTAssertTrue(prepared.html.contains("word-spacing:0.12em"))
    }

    @MainActor
    func testExplicitTypographyOverridesPublisherStylesInRenderedBook() async throws {
        let prepared = EPUBDocumentBuilder.prepare(
            fragment: "<style>p{font-family:serif;font-size:12px;line-height:1;letter-spacing:0}</style><p id='sample'>Actual book <em>text</em></p>",
            preferences: EPUBReaderPreferences(fontFamily: .system, fontSize: 24, lineHeight: 1.8, characterSpacing: 0.04),
            baseURL: URL(string: "https://kavita.example.com")!
        )
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        let loaded = expectation(description: "Styled book loaded")
        let delegate = EPUBTestNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(prepared.html, baseURL: URL(string: "about:blank"))
        await fulfillment(of: [loaded], timeout: Self.webViewLoadTimeout)
        let result = try await webView.evaluateJavaScript("""
            (() => { const p = getComputedStyle(document.querySelector('p'));
            return [p.fontFamily, p.fontSize, p.lineHeight, p.letterSpacing,
                    getComputedStyle(document.querySelector('em')).fontStyle]; })()
            """) as? [String]
        XCTAssertTrue(try XCTUnwrap(result?.first).contains("system"))
        XCTAssertEqual(result?[1], "24px")
        let lineHeight = try XCTUnwrap(Double(try XCTUnwrap(result?[2]).replacingOccurrences(of: "px", with: "")))
        XCTAssertEqual(lineHeight, 43.2, accuracy: 0.001)
        XCTAssertEqual(result?[3], "0.96px")
        XCTAssertEqual(result?[4], "italic")
    }

    @MainActor
    func testPagedDocumentsAndNavigationIncludeDirectionalPageDepthCue() throws {
        let prepared = EPUBDocumentBuilder.prepare(
            fragment: "<p>Page cue</p>",
            preferences: EPUBReaderPreferences(mode: .paged),
            baseURL: try XCTUnwrap(URL(string: "https://kavita.example.com"))
        )
        let script = EPUBReaderScriptTesting.observationScript(isPaged: true)

        XCTAssertTrue(prepared.html.contains("id=\"tsundoku-page-cue\""))
        XCTAssertTrue(prepared.html.contains("linear-gradient(to left"))
        XCTAssertTrue(prepared.html.contains("prefers-reduced-motion:reduce"))
        XCTAssertTrue(script.contains("direction > 0 ? 'next' : 'previous'"))
    }

    func testHTMLWrappingRemovesScriptsCredentialsAndRewritesResources() throws {
        let fragment = """
        <script>alert('bad')</script>
        <p onclick="bad()">Hello</p>
        <img src="https://kavita.example.com/api/Book/5/book-resources?apiKey=secret&file=Images%2Fcover.jpg">
        """
        let prepared = EPUBDocumentBuilder.prepare(
            fragment: fragment,
            preferences: EPUBReaderPreferences(),
            baseURL: URL(string: "https://kavita.example.com")!
        )
        XCTAssertFalse(prepared.html.localizedCaseInsensitiveContains("<script"))
        XCTAssertFalse(prepared.html.contains("onclick"))
        XCTAssertFalse(prepared.html.contains("secret"))
        XCTAssertTrue(prepared.html.contains("tsundoku-resource://remote/"))
        XCTAssertTrue(prepared.html.contains("Content-Security-Policy"))
        let remote = try XCTUnwrap(prepared.resources.values.first)
        XCTAssertFalse(remote.localizedCaseInsensitiveContains("apikey"))
        let components = try XCTUnwrap(URLComponents(string: remote))
        XCTAssertEqual(components.queryItems?.first(where: { $0.name == "file" })?.value, "Images/cover.jpg")
    }

    func testResourceRewritingCoalescesReferencesThatOnlyDifferByCredentials() throws {
        let fragment = """
        <img src="https://kavita.example.com/api/Book/5/book-resources?apiKey=first&file=Images%2Fcover.jpg">
        <img src="https://kavita.example.com/api/Book/5/book-resources?apiKey=second&file=Images%2Fcover.jpg">
        """

        let prepared = EPUBDocumentBuilder.prepare(
            fragment: fragment,
            preferences: EPUBReaderPreferences(),
            baseURL: try XCTUnwrap(URL(string: "https://kavita.example.com"))
        )

        XCTAssertEqual(prepared.resources.count, 1)
        XCTAssertFalse(prepared.html.contains("first"))
        XCTAssertFalse(prepared.html.contains("second"))
        XCTAssertEqual(
            prepared.html.components(separatedBy: "tsundoku-resource://remote/").count - 1,
            2
        )
    }

    func testPagedLayoutOwnsViewportGeometryDespitePublisherCSS() throws {
        let fragment = """
        <style>body{width:61px;padding:33px}.book-content{width:72px;padding:19px}</style>
        <p>Reader content</p>
        """
        let prepared = EPUBDocumentBuilder.prepare(
            fragment: fragment,
            preferences: EPUBReaderPreferences(horizontalMargin: 24),
            baseURL: URL(string: "https://kavita.example.com")!
        )
        XCTAssertTrue(prepared.html.contains("width:100vw!important"))
        XCTAssertTrue(prepared.html.contains("padding:0 24.0px!important"))
        XCTAssertTrue(prepared.html.contains("column-width:calc(100vw - 48.0px)!important"))
        XCTAssertTrue(prepared.html.contains("column-gap:48.0px!important"))
    }

    @MainActor
    func testPagedColumnsUseWholeViewportOffsets() async throws {
        let paragraphs = (0..<180)
            .map { "<p>Paragraph \($0) contains enough words to exercise EPUB pagination consistently.</p>" }
            .joined()
        let prepared = EPUBDocumentBuilder.prepare(
            fragment: paragraphs,
            preferences: EPUBReaderPreferences(horizontalMargin: 24),
            baseURL: URL(string: "https://kavita.example.com")!
        )
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        let loaded = expectation(description: "EPUB HTML loaded")
        let delegate = EPUBTestNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(prepared.html, baseURL: URL(string: "about:blank"))
        await fulfillment(of: [loaded], timeout: Self.webViewLoadTimeout)

        let result = try await webView.evaluateJavaScript(
            """
            (() => {
              const viewport = document.documentElement.clientWidth;
              const positions = Array.from(document.querySelectorAll('p'))
                .map(node => node.getBoundingClientRect().left)
                .sort((a, b) => a - b)
                .filter((value, index, values) => index === 0 || Math.abs(value - values[index - 1]) > 1);
              return [viewport, document.documentElement.scrollWidth, positions[0], positions[1]];
            })()
            """
        )
        let metrics = try XCTUnwrap(result as? [NSNumber])
        let viewportWidth = metrics[0].doubleValue
        let scrollWidth = metrics[1].doubleValue
        XCTAssertGreaterThan(scrollWidth, viewportWidth)
        XCTAssertEqual(metrics[2].doubleValue, 24, accuracy: 1)
        XCTAssertEqual(metrics[3].doubleValue - metrics[2].doubleValue, viewportWidth, accuracy: 1)
        XCTAssertGreaterThan(Int(ceil(scrollWidth / viewportWidth)), 1)

        let secondPage = try await webView.evaluateJavaScript(
            """
            (() => {
              const root = document.scrollingElement;
              root.scrollTo({left:root.clientWidth,behavior:'auto'});
              return Math.round(root.scrollLeft / root.clientWidth) + 1;
            })()
            """
        )
        XCTAssertEqual((secondPage as? NSNumber)?.intValue, 2)
    }

    func testEPUBReaderModeUsesUserFacingLayoutNames() {
        XCTAssertEqual(EPUBReaderMode.paged.title, "Paged")
        XCTAssertEqual(EPUBReaderMode.scrolling.title, "Vertical scroll")
    }

    func testVerticalSectionOverscrollRequestsTheAdjacentSection() {
        XCTAssertEqual(
            EPUBSectionBoundaryNavigation.requestedNext(
                offset: 1_037,
                minimumOffset: 0,
                maximumOffset: 1_000
            ),
            true
        )
        XCTAssertEqual(
            EPUBSectionBoundaryNavigation.requestedNext(
                offset: -37,
                minimumOffset: 0,
                maximumOffset: 1_000
            ),
            false
        )
        XCTAssertNil(
            EPUBSectionBoundaryNavigation.requestedNext(
                offset: 1_035,
                minimumOffset: 0,
                maximumOffset: 1_000
            )
        )
    }

    func testSectionTransitionFollowsTheReaderDirection() {
        XCTAssertEqual(
            EPUBSpineTransitionMotion.insertionEdge(mode: .scrolling, next: true),
            .bottom
        )
        XCTAssertEqual(
            EPUBSpineTransitionMotion.insertionEdge(mode: .scrolling, next: false),
            .top
        )
        XCTAssertEqual(
            EPUBSpineTransitionMotion.insertionEdge(mode: .paged, next: true),
            .trailing
        )
        XCTAssertEqual(
            EPUBSpineTransitionMotion.insertionEdge(mode: .paged, next: false),
            .leading
        )
    }

    func testSectionPrefetchStartsBeforeTheReaderReachesAnEdge() {
        XCTAssertEqual(EPUBSpinePrefetchPolicy.targets(currentSpine: 6, spineCount: 20), [7, 5, 8, 4, 9, 3])
        XCTAssertEqual(EPUBSpinePrefetchPolicy.targets(currentSpine: 0, spineCount: 20), [1, 2, 3])
        XCTAssertEqual(EPUBSpinePrefetchPolicy.targets(currentSpine: 19, spineCount: 20), [18, 17, 16])
        XCTAssertEqual(EPUBSpinePrefetchPolicy.targets(currentSpine: 0, spineCount: 1), [])
        // A forward handoff retains the already prepared second destination.
        let current = Set(EPUBSpinePrefetchPolicy.targets(currentSpine: 6, spineCount: 20))
        let next = Set(EPUBSpinePrefetchPolicy.targets(currentSpine: 7, spineCount: 20))
        XCTAssertTrue(current.intersection(next).contains(8))
    }

    func testResourceCacheCoalescesConcurrentRequestsAndReusesCompletedBytes() async throws {
        let cache = EPUBResourceCache()
        let counter = EPUBResourceLoadCounter()
        let key = EPUBResourceCache.Key(book: BookKey(serverID: ServerID(), remoteID: "book"), revision: "1", url: URL(string: "https://example.com/font.woff2")!)
        let load: @Sendable () async throws -> Data = {
            await counter.increment()
            try await Task.sleep(for: .milliseconds(40))
            return Data([1, 2, 3])
        }
        async let first = cache.data(for: key, load: load)
        async let second = cache.data(for: key, load: load)
        let values = try await [first, second]
        XCTAssertEqual(values, [Data([1, 2, 3]), Data([1, 2, 3])])
        let third = try await cache.data(for: key, load: load)
        XCTAssertEqual(third, values[0])
        let calls = await counter.value
        XCTAssertEqual(calls, 1)
    }

    func testResourceCacheScopesBooksRevisionsAndServersAndEvictsToBudget() async throws {
        let cache = EPUBResourceCache(byteLimit: 4)
        let counter = EPUBResourceLoadCounter()
        let server = ServerID()
        let url = URL(string: "https://example.com/shared.png")!
        let keys = [
            EPUBResourceCache.Key(book: BookKey(serverID: server, remoteID: "a"), revision: "1", url: url),
            EPUBResourceCache.Key(book: BookKey(serverID: server, remoteID: "b"), revision: "1", url: url),
            EPUBResourceCache.Key(book: BookKey(serverID: server, remoteID: "a"), revision: "2", url: url),
            EPUBResourceCache.Key(book: BookKey(serverID: ServerID(), remoteID: "a"), revision: "1", url: url)
        ]
        let load: @Sendable () async throws -> Data = { await counter.increment(); return Data([1, 2]) }
        for key in keys { _ = try await cache.data(for: key, load: load) }
        _ = try await cache.data(for: keys[0], load: load)
        let calls = await counter.value
        XCTAssertEqual(calls, 5, "The oldest resource must be fetched again after eviction")
        await cache.removeAll()
        _ = try await cache.data(for: keys[0], load: load)
        let afterPurge = await counter.value
        XCTAssertEqual(afterPurge, 6)
    }

    func testResourceCacheAllowsRetryAfterFailure() async throws {
        let cache = EPUBResourceCache()
        let key = EPUBResourceCache.Key(book: BookKey(serverID: ServerID(), remoteID: "book"), revision: "1", url: URL(string: "https://example.com/image.png")!)
        do {
            _ = try await cache.data(for: key) { throw URLError(.timedOut) }
            XCTFail("Expected the first transfer to fail")
        } catch {}
        let bytes = try await cache.data(for: key) { Data([7]) }
        XCTAssertEqual(bytes, Data([7]))
    }

    @MainActor
    func testRenderReadinessWaitsForRestorationAndLayoutWithoutFixedDelay() async throws {
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1024, height: 1366))
        let loaded = expectation(description: "iPad-sized section loaded")
        let delegate = EPUBTestNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(
            "<html style='height:4000px'><body style='min-height:4000px'>Test section</body></html>",
            baseURL: nil
        )
        await fulfillment(of: [loaded], timeout: Self.webViewLoadTimeout)
        let script = EPUBRenderReadiness.script(
            restoration: "document.scrollingElement.scrollTop = 900;"
        )
        let restored = try await webView.callAsyncJavaScript(
            script, arguments: [:], in: nil, contentWorld: .page
        )
        XCTAssertEqual(restored as? Bool, true)
        // An off-screen WKWebView can briefly report its previous scroll
        // position (0) to a separate script while the UI process catches
        // up; it settles on the restored offset without further work.
        var offset: NSNumber?
        try await waitUntil(timeout: .seconds(5)) {
            offset = try await webView.evaluateJavaScript("window.scrollY") as? NSNumber
            return offset?.intValue == 900
        }
        XCTAssertEqual(offset?.intValue, 900)
        XCTAssertFalse(script.contains("setTimeout"))
    }

    func testBoundaryGestureRearmsAcrossRepeatedCachedSectionVisits() {
        var gesture = EPUBBoundaryGestureState()
        for _ in 0..<100 {
            gesture.observe(offset: 1040, minimumOffset: 0, maximumOffset: 1000)
            XCTAssertEqual(gesture.finish(), true)
            XCTAssertNil(gesture.finish(), "A drag must never dispatch twice")
            gesture.observe(offset: -40, minimumOffset: 0, maximumOffset: 1000)
            XCTAssertEqual(gesture.finish(), false)
        }
    }

    func testPullingBackBelowTheThresholdCancelsTheSectionMove() {
        var gesture = EPUBBoundaryGestureState()
        gesture.observe(offset: 1040, minimumOffset: 0, maximumOffset: 1000)
        gesture.observe(offset: 1010, minimumOffset: 0, maximumOffset: 1000)
        XCTAssertNil(gesture.finish(), "Easing back below the threshold cancels")
        gesture.observe(offset: -45, minimumOffset: 0, maximumOffset: 1000)
        gesture.observe(offset: -20, minimumOffset: 0, maximumOffset: 1000)
        XCTAssertNil(gesture.finish())
        gesture.observe(offset: 1040, minimumOffset: 0, maximumOffset: 1000)
        gesture.observe(offset: 1010, minimumOffset: 0, maximumOffset: 1000)
        gesture.observe(offset: 1045, minimumOffset: 0, maximumOffset: 1000)
        XCTAssertEqual(gesture.finish(), true, "Pulling out again re-arms it")
    }

    func testBoundaryGestureCancellationAndRetractionAllowRetry() {
        var gesture = EPUBBoundaryGestureState()
        gesture.observe(offset: 1040, minimumOffset: 0, maximumOffset: 1000)
        gesture.reset()
        XCTAssertNil(gesture.finish())
        gesture.observe(offset: 1040, minimumOffset: 0, maximumOffset: 1000)
        gesture.observe(offset: 950, minimumOffset: 0, maximumOffset: 1000)
        XCTAssertNil(gesture.finish())
        gesture.observe(offset: 1040, minimumOffset: 0, maximumOffset: 1000)
        XCTAssertEqual(gesture.finish(), true)
    }

    func testBoundaryGestureHandlesShortSectionsAndReleaseOnlySample() {
        var gesture = EPUBBoundaryGestureState()
        gesture.observe(offset: 36, minimumOffset: 0, maximumOffset: 0)
        XCTAssertEqual(gesture.finish(), true)
        gesture.observe(offset: -36, minimumOffset: 0, maximumOffset: 0)
        XCTAssertEqual(gesture.finish(), false)
        gesture.observe(offset: 20, minimumOffset: 0, maximumOffset: 0)
        XCTAssertNil(gesture.finish())
    }

    func testQuickBoundaryReleaseUsesOutwardDragAndRejectsInteriorFlicks() {
        XCTAssertEqual(EPUBSectionBoundaryNavigation.releaseFallback(
            startOffset: 1000, translation: -100, velocity: -600, minimumOffset: 0, maximumOffset: 1000
        ), true)
        XCTAssertEqual(EPUBSectionBoundaryNavigation.releaseFallback(
            startOffset: 0, translation: 100, velocity: 600, minimumOffset: 0, maximumOffset: 1000
        ), false)
        XCTAssertNil(EPUBSectionBoundaryNavigation.releaseFallback(
            startOffset: 500, translation: -600, velocity: -600, minimumOffset: 0, maximumOffset: 1000
        ))
        XCTAssertNil(EPUBSectionBoundaryNavigation.releaseFallback(
            startOffset: 1000, translation: 100, velocity: 600, minimumOffset: 0, maximumOffset: 1000
        ))
        XCTAssertNil(EPUBSectionBoundaryNavigation.releaseFallback(
            startOffset: 1000, translation: -30, velocity: -600, minimumOffset: 0, maximumOffset: 1000
        ))
        XCTAssertEqual(EPUBSectionBoundaryNavigation.releaseFallback(
            startOffset: 0, translation: -100, velocity: -600, minimumOffset: 0, maximumOffset: 0
        ), true)
    }

    func testReleasingWhileEasingBackNeverFallsBackToAMove() {
        // Pulled far, then moved back toward the text before letting go.
        XCTAssertNil(EPUBSectionBoundaryNavigation.releaseFallback(
            startOffset: 1000, translation: -100, velocity: 300, minimumOffset: 0, maximumOffset: 1000
        ))
        XCTAssertNil(EPUBSectionBoundaryNavigation.releaseFallback(
            startOffset: 0, translation: 100, velocity: -300, minimumOffset: 0, maximumOffset: 1000
        ))
        // Held still before letting go.
        XCTAssertNil(EPUBSectionBoundaryNavigation.releaseFallback(
            startOffset: 1000, translation: -100, velocity: 0, minimumOffset: 0, maximumOffset: 1000
        ))
    }

    func testThemeOnlyReloadPreservesRenderedPage() {
        let original = EPUBReaderPreferences(theme: .dark)
        let black = EPUBReaderPreferences(theme: .black)
        XCTAssertEqual(
            EPUBPreferenceReloadPolicy.renderedPage(
                from: original,
                to: black,
                currentRenderedPage: 2
            ),
            2
        )

        var resized = black
        resized.fontSize += 1
        XCTAssertNil(
            EPUBPreferenceReloadPolicy.renderedPage(
                from: black,
                to: resized,
                currentRenderedPage: 2
            )
        )

        var scrolling = black
        scrolling.mode = .scrolling
        XCTAssertNil(
            EPUBPreferenceReloadPolicy.renderedPage(
                from: black,
                to: scrolling,
                currentRenderedPage: 2
            )
        )
    }

    @MainActor
    func testPagedLocatorIgnoresCloserParagraphInOffscreenColumn() async throws {
        let fragment = """
        <style>
        .book-content p { margin: 0; }
        .book-content #visible { margin-top: 300px; }
        .book-content #offscreen { break-before: column; margin-top: 100px; }
        </style>
        <p id="visible">Visible page paragraph.</p>
        <p id="offscreen">Offscreen page paragraph.</p>
        """
        let prepared = EPUBDocumentBuilder.prepare(
            fragment: fragment,
            preferences: EPUBReaderPreferences(horizontalMargin: 24),
            baseURL: URL(string: "https://kavita.example.com")!
        )
        let handler = EPUBTestScriptMessageHandler()
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(handler, name: "readerEvent")
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 700),
            configuration: configuration
        )
        let loaded = expectation(description: "Locator fixture loaded")
        let delegate = EPUBTestNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(prepared.html, baseURL: URL(string: "about:blank"))
        await fulfillment(of: [loaded], timeout: Self.webViewLoadTimeout)

        try await webView.evaluateJavaScript(
            EPUBReaderScriptTesting.observationScript(initialRenderedPage: 1)
        )
        try await Task.sleep(for: .milliseconds(100))
        try await webView.evaluateJavaScript("window.tsundokuReport(false)")
        try await Task.sleep(for: .milliseconds(50))

        let message = try XCTUnwrap(handler.messages.last)
        XCTAssertEqual(message["locator"] as? String, "//body/main[1]/p[1]")
        XCTAssertEqual((message["page"] as? NSNumber)?.intValue, 1)
    }

    @MainActor
    func testLastPagedColumnHasSymmetricMarginsAndExactViewportOffset() async throws {
        let fragment = """
        <style>
        .book-content p { margin: 0; }
        .book-content #second { break-before: column; }
        </style>
        <p id="first">First rendered page.</p>
        <p id="second">Second rendered page.</p>
        """
        let prepared = EPUBDocumentBuilder.prepare(
            fragment: fragment,
            preferences: EPUBReaderPreferences(horizontalMargin: 24),
            baseURL: URL(string: "https://kavita.example.com")!
        )
        let handler = EPUBTestScriptMessageHandler()
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(handler, name: "readerEvent")
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 700),
            configuration: configuration
        )
        let loaded = expectation(description: "Last-page inset fixture loaded")
        let delegate = EPUBTestNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(prepared.html, baseURL: URL(string: "about:blank"))
        await fulfillment(of: [loaded], timeout: Self.webViewLoadTimeout)

        try await webView.evaluateJavaScript(
            EPUBReaderScriptTesting.observationScript(initialRenderedPage: 2)
        )
        try await Task.sleep(for: .milliseconds(100))
        let result = try await webView.evaluateJavaScript(
            """
            (() => {
              const root = document.scrollingElement;
              const rect = document.querySelector('#second').getBoundingClientRect();
              return [root.clientWidth, root.scrollWidth, root.scrollLeft, rect.left, rect.right];
            })()
            """
        )
        let metrics = try XCTUnwrap(result as? [NSNumber])
        XCTAssertEqual(metrics[0].doubleValue, 390, accuracy: 1)
        XCTAssertEqual(metrics[1].doubleValue, 780, accuracy: 1)
        XCTAssertEqual(metrics[2].doubleValue, 390, accuracy: 1)
        XCTAssertEqual(metrics[3].doubleValue, 24, accuracy: 1)
        XCTAssertEqual(metrics[4].doubleValue, 366, accuracy: 1)
        let message = try XCTUnwrap(handler.messages.last)
        XCTAssertEqual((message["page"] as? NSNumber)?.intValue, 2)
        XCTAssertEqual((message["pageCount"] as? NSNumber)?.intValue, 2)
    }

    @MainActor
    func testSelectionBlocksSwipesUntilWebKitReportsDismissal() async throws {
        let handler = EPUBTestScriptMessageHandler()
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(handler, name: "readerEvent")
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700), configuration: configuration)
        let loaded = expectation(description: "Selection fixture loaded")
        let delegate = EPUBTestNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString("<meta name='viewport' content='width=device-width'><p>Selectable text</p>", baseURL: nil)
        await fulfillment(of: [loaded], timeout: Self.webViewLoadTimeout)
        try await webView.evaluateJavaScript(EPUBReaderScriptTesting.observationScript())
        try await waitUntil { handler.messages.contains { $0["page"] != nil } }
        try await webView.evaluateJavaScript("getSelection().selectAllChildren(document.querySelector('p'))")
        try await waitUntil { handler.messages.contains { $0["selection"] as? Bool == true } }
        for direction in [-1, 1] {
            let result = try await webView.evaluateJavaScript("window.tsundokuTurnPage(\(direction), true)")
            XCTAssertTrue(result is NSNull, "A swipe must not signal a section boundary")
        }
        let text = try await webView.evaluateJavaScript("getSelection().toString()")
        XCTAssertEqual(text as? String, "Selectable text")
        try await webView.evaluateJavaScript("getSelection().removeAllRanges()")
        try await waitUntil { handler.messages.contains { $0["selection"] as? Bool == false } }
        XCTAssertEqual(handler.messages.compactMap { $0["selection"] as? Bool }, [true, false])
        let boundary = try await webView.evaluateJavaScript("window.tsundokuTurnPage(-1, true)")
        XCTAssertEqual(boundary as? Bool, false)
    }

    @MainActor
    func testLandscapeEPUBSpreadsHaveTwoColumnsAndWholeSpreadTurns() async throws {
        // Five forced pages exercise both full pairs and the odd final page.
        let fragment = "<style>p{margin:0}p+p{break-before:column}</style>"
            + (1...5).map { "<p id='p\($0)'>Page \($0)</p>" }.joined()
        let prepared = EPUBDocumentBuilder.prepare(
            fragment: fragment, preferences: EPUBReaderPreferences(),
            baseURL: URL(string: "https://kavita.example.com")!, isTablet: true
        )
        let handler = EPUBTestScriptMessageHandler()
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(handler, name: "readerEvent")
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1366, height: 1024), configuration: configuration)
        // Page turns are smooth scrolls. In a WKWebView outside a window
        // WebKit throttles them, and with the main thread busy (the parallel
        // Swift Testing suites) a turn could be dropped outright. The reader
        // always runs in a window, so host the view in one.
        let window = UIWindow(frame: webView.frame)
        window.addSubview(webView)
        window.isHidden = false
        defer { window.isHidden = true }
        let loaded = expectation(description: "Landscape spreads loaded")
        let delegate = EPUBTestNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(prepared.html, baseURL: URL(string: "about:blank"))
        await fulfillment(of: [loaded], timeout: Self.webViewLoadTimeout)
        try await webView.evaluateJavaScript(EPUBReaderScriptTesting.observationScript())
        try await waitUntil { handler.messages.last?["locator"] != nil }
        let initialValue = try await webView.evaluateJavaScript("""
        (() => {
          const root = document.scrollingElement;
          const a = document.getElementById('p1').getBoundingClientRect();
          const b = document.getElementById('p2').getBoundingClientRect();
          return [root.clientWidth,root.scrollWidth,a.left,a.right,b.left,b.right];
        })()
        """)
        let initial = try XCTUnwrap(initialValue as? [NSNumber])
        XCTAssertEqual(initial[0].doubleValue, 1366, accuracy: 1)
        XCTAssertEqual(initial[1].doubleValue, 4098, accuracy: 1)
        XCTAssertEqual(initial[2].doubleValue, 24, accuracy: 1)
        XCTAssertEqual(initial[3].doubleValue, 659, accuracy: 1)
        XCTAssertEqual(initial[4].doubleValue, 707, accuracy: 1)
        XCTAssertEqual(initial[5].doubleValue, 1342, accuracy: 1)
        XCTAssertEqual(handler.messages.last?["locator"] as? String, "//body/main[1]/p[1]")
        for page in 2...3 {
            let moved = try await webView.evaluateJavaScript("window.tsundokuTurnPage(1)")
            XCTAssertEqual(moved as? Bool, true)
            // A turn is a smooth scroll and a 400 ms settle timer; the next
            // turn is ignored until it settles, so wait for its report.
            var offset = -1.0
            try await waitUntil {
                offset = try await webView.evaluateJavaScript("document.scrollingElement.scrollLeft") as? Double ?? -1
                return (handler.messages.last?["page"] as? NSNumber)?.intValue == page
                    && handler.messages.last?["settled"] as? Bool == true
            }
            let history = Self.describe(handler.messages.suffix(4))
            XCTAssertEqual(offset, Double(page - 1) * 1366, accuracy: 1, "turn to \(page): \(history)")
            XCTAssertEqual((handler.messages.last?["page"] as? NSNumber)?.intValue, page, "turn to \(page): \(history)")
            XCTAssertEqual((handler.messages.last?["pageCount"] as? NSNumber)?.intValue, 3, "turn to \(page): \(history)")
        }
        let atEnd = try await webView.evaluateJavaScript("window.tsundokuTurnPage(1)")
        XCTAssertEqual(atEnd as? Bool, false)
        let previous = try await webView.evaluateJavaScript("window.tsundokuTurnPage(-1)")
        XCTAssertEqual(previous as? Bool, true)
        try await waitUntil {
            (handler.messages.last?["page"] as? NSNumber)?.intValue == 2
                && handler.messages.last?["settled"] as? Bool == true
        }
        XCTAssertEqual((handler.messages.last?["page"] as? NSNumber)?.intValue, 2,
                       "turn back: \(Self.describe(handler.messages.suffix(4)))")
        // Rotation reflows around the same paragraph without settling progress.
        let baseline = handler.messages.count
        let locator = handler.messages.last?["locator"] as? String
        for size in [CGSize(width: 1024, height: 1366), CGSize(width: 1366, height: 1024)] {
            webView.frame.size = size
            webView.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertEqual(handler.messages.last?["locator"] as? String, locator)
            XCTAssertFalse(handler.messages.dropFirst(baseline).contains { $0["settled"] as? Bool == true })
        }
    }

    @MainActor
    func testEPUBSpreadsStaySingleOnPhonePortraitNarrowWindowAndOptOut() async throws {
        for (tablet, enabled, mode, size) in [
            (false, true, EPUBReaderMode.paged, CGSize(width: 844, height: 390)),
            (true, true, .paged, CGSize(width: 1024, height: 1366)),
            (true, true, .paged, CGSize(width: 650, height: 600)),
            (true, false, .paged, CGSize(width: 1366, height: 1024)),
            (true, true, .scrolling, CGSize(width: 1366, height: 1024))
        ] {
            let prepared = EPUBDocumentBuilder.prepare(
                fragment: "<p>One page</p>",
                preferences: EPUBReaderPreferences(twoPageLandscape: enabled, mode: mode),
                baseURL: URL(string: "https://kavita.example.com")!, isTablet: tablet
            )
            let webView = WKWebView(frame: CGRect(origin: .zero, size: size))
            let loaded = expectation(description: "Single-column layout loaded")
            let delegate = EPUBTestNavigationDelegate { loaded.fulfill() }
            webView.navigationDelegate = delegate
            webView.loadHTMLString(prepared.html, baseURL: URL(string: "about:blank"))
            await fulfillment(of: [loaded], timeout: Self.webViewLoadTimeout)
            let columns = try await webView.evaluateJavaScript("getComputedStyle(document.querySelector('.book-content')).columnCount")
            XCTAssertNotEqual(columns as? String, "2")
        }
    }

    @MainActor
    func testVerticalScrollReportsTheFinalPartialViewportAsTheLastPage() async throws {
        let prepared = EPUBDocumentBuilder.prepare(
            fragment: "<div style=\"height:1500px\">Vertical reader content</div>",
            preferences: EPUBReaderPreferences(mode: .scrolling),
            baseURL: URL(string: "https://kavita.example.com")!
        )
        let handler = EPUBTestScriptMessageHandler()
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(handler, name: "readerEvent")
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 390, height: 700),
            configuration: configuration
        )
        let loaded = expectation(description: "Vertical EPUB fixture loaded")
        let delegate = EPUBTestNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(prepared.html, baseURL: URL(string: "about:blank"))
        await fulfillment(of: [loaded], timeout: Self.webViewLoadTimeout)

        try await webView.evaluateJavaScript(
            EPUBReaderScriptTesting.observationScript(isPaged: false)
        )
        try await Task.sleep(for: .milliseconds(100))
        try await webView.evaluateJavaScript(
            "document.scrollingElement.scrollTo({top:document.scrollingElement.scrollHeight,behavior:'auto'});"
        )
        try await webView.evaluateJavaScript("window.tsundokuReport(true)")
        try await Task.sleep(for: .milliseconds(50))

        let message = try XCTUnwrap(handler.messages.last)
        let page = try XCTUnwrap((message["page"] as? NSNumber)?.intValue)
        let pageCount = try XCTUnwrap((message["pageCount"] as? NSNumber)?.intValue)
        let percentage = try XCTUnwrap(message["percentage"] as? Double)
        XCTAssertGreaterThan(pageCount, 1)
        XCTAssertEqual(page, pageCount)
        XCTAssertEqual(percentage, 1, accuracy: 0.001)
    }

    @MainActor
    func testFoldingRetainsEPUBParagraphWithoutSettling() async throws {
        for paged in [true, false] {
            let fragment = (1...80).map { "<p id='p\($0)'>Paragraph \($0). " + String(repeating: "Reading across a changing viewport. ", count: 10) + "</p>" }.joined()
            let prepared = EPUBDocumentBuilder.prepare(
                fragment: fragment,
                preferences: EPUBReaderPreferences(mode: paged ? .paged : .scrolling),
                baseURL: URL(string: "https://kavita.example.com")!
            )
            let handler = EPUBTestScriptMessageHandler()
            let configuration = WKWebViewConfiguration()
            configuration.userContentController.add(handler, name: "readerEvent")
            let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
            let loaded = expectation(description: "Fold fixture loaded")
            let delegate = EPUBTestNavigationDelegate { loaded.fulfill() }
            webView.navigationDelegate = delegate
            webView.loadHTMLString(prepared.html, baseURL: URL(string: "about:blank"))
            await fulfillment(of: [loaded], timeout: Self.webViewLoadTimeout)
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                webView.callAsyncJavaScript(
                    EPUBRenderReadiness.script(restoration: EPUBReaderScriptTesting.observationScript(
                        locatorJSON: "\"//body/main[1]/p[24]\"", isPaged: paged)),
                    arguments: [:], in: nil, in: .page
                ) { result in
                    continuation.resume(with: result.map { _ in () })
                }
            }
            try await Task.sleep(for: .milliseconds(500))
            let initialLocator = try XCTUnwrap(handler.messages.last?["locator"] as? String)
            let initialPercentage = try XCTUnwrap(handler.messages.last?["percentage"] as? Double)
            let baselineCount = handler.messages.count
            for size in [CGSize(width: 740, height: 650), CGSize(width: 600, height: 820), CGSize(width: 390, height: 844)] {
                webView.frame.size = size
                webView.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(500))
                let result = try await webView.evaluateJavaScript("""
                (() => {
                  const node = document.evaluate('\(initialLocator)', document, null, XPathResult.FIRST_ORDERED_NODE_TYPE, null).singleNodeValue;
                  const r = node.getBoundingClientRect();
                  const root = document.scrollingElement;
                  return {visible:r.right > 0 && r.left < innerWidth && r.bottom > 0 && r.top < innerHeight,
                          offset:root.scrollLeft, width:root.clientWidth};
                })()
                """)
                let metrics = try XCTUnwrap(result as? [String: Any])
                XCTAssertEqual(metrics["visible"] as? Bool, true)
                if paged {
                    let offset = try XCTUnwrap(metrics["offset"] as? Double)
                    let width = try XCTUnwrap(metrics["width"] as? Double)
                    XCTAssertEqual(offset / width, (offset / width).rounded(), accuracy: 0.005)
                }
                XCTAssertFalse(handler.messages.dropFirst(baselineCount).contains { $0["settled"] as? Bool == true })
                XCTAssertEqual(try XCTUnwrap(handler.messages.last?["locator"] as? String), initialLocator)
                XCTAssertEqual(try XCTUnwrap(handler.messages.last?["percentage"] as? Double), initialPercentage, accuracy: 0.00001)
            }
            // A real turn after reflow still settles.
            if paged {
                try await webView.evaluateJavaScript("window.tsundokuTurnPage(1)")
                let deadline = ContinuousClock.now + .seconds(10)
                while !handler.messages.contains(where: { $0["settled"] as? Bool == true }),
                      ContinuousClock.now < deadline {
                    try await Task.sleep(for: .milliseconds(50))
                }
                XCTAssertTrue(handler.messages.contains { $0["settled"] as? Bool == true })
            }
        }
    }

    @MainActor
    func testBlackThemeUsesTrueBlackBackgroundAndWhiteText() async throws {
        let prepared = EPUBDocumentBuilder.prepare(
            fragment: "<p style=\"background-color:white;color:black\">Reader content</p>",
            preferences: EPUBReaderPreferences(theme: .black),
            baseURL: URL(string: "https://kavita.example.com")!
        )

        XCTAssertEqual(EPUBTheme.black.title, "Black")
        XCTAssertTrue(prepared.html.contains("background:#000000!important"))
        XCTAssertTrue(prepared.html.contains("color:#ffffff!important"))
        XCTAssertTrue(prepared.html.contains("background-color:transparent!important;color:#ffffff!important"))

        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        let loaded = expectation(description: "Black EPUB theme loaded")
        let delegate = EPUBTestNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(prepared.html, baseURL: URL(string: "about:blank"))
        await fulfillment(of: [loaded], timeout: Self.webViewLoadTimeout)

        let result = try await webView.evaluateJavaScript(
            """
            (() => {
              const paragraph = document.querySelector('p');
              return [
                getComputedStyle(document.body).backgroundColor,
                getComputedStyle(document.body).color,
                getComputedStyle(paragraph).backgroundColor,
                getComputedStyle(paragraph).color
              ];
            })()
            """
        )
        let colors = try XCTUnwrap(result as? [String])
        XCTAssertEqual(colors, [
            "rgb(0, 0, 0)",
            "rgb(255, 255, 255)",
            "rgba(0, 0, 0, 0)",
            "rgb(255, 255, 255)"
        ])
    }

    func testSectionSelectionChecksOnlyOneEntryWhenSpinesAreShared() throws {
        let first = EPUBTableOfContentsItem(title: "Chapter One", part: "//body/h1[1]", page: 0)
        let second = EPUBTableOfContentsItem(title: "Chapter Two", part: "//body/h1[2]", page: 0)
        let selected = EPUBSectionSelection.selectedID(
            in: [first, second],
            currentSpine: 0,
            currentLocator: nil
        )

        XCTAssertEqual(selected, first.id)
        XCTAssertNotEqual(selected, second.id)
    }

    func testSectionSelectionPrefersExactLocatorIncludingNestedEntries() throws {
        let child = EPUBTableOfContentsItem(title: "Nested", part: "//body/h2[1]", page: 0)
        let parent = EPUBTableOfContentsItem(
            title: "Parent",
            part: "//body/h1[1]",
            page: 0,
            children: [child]
        )

        XCTAssertEqual(
            EPUBSectionSelection.selectedID(
                in: [parent],
                currentSpine: 0,
                currentLocator: "//body/h2[1]"
            ),
            child.id
        )
    }

    func testSectionSelectionIgnoresALocatorFromAnotherSection() {
        // Chapter files can share XPaths, so a locator in section 14 must
        // not select an entry in section 3 that happens to use the same one.
        let early = EPUBTableOfContentsItem(title: "Chapter 1", part: "//body/h1[1]", page: 3)
        let current = EPUBTableOfContentsItem(title: "Chapter 6", part: "//body/h2[1]", page: 14)
        XCTAssertEqual(
            EPUBSectionSelection.selectedID(in: [early, current], currentSpine: 14, currentLocator: "//body/h1[1]"),
            current.id
        )
        XCTAssertEqual(
            EPUBSectionSelection.currentTitle(in: [early, current], currentSpine: 14, currentLocator: "//body/h1[1]"),
            "Chapter 6"
        )
    }

    func testBookmarkLocationHasUsableFallbackBeforeWebViewReports() {
        XCTAssertEqual(EPUBBookmarkLocation.normalized(nil), "//body")
        XCTAssertEqual(EPUBBookmarkLocation.normalized(""), "//body")
        XCTAssertEqual(EPUBBookmarkLocation.normalized("//body/p[3]"), "//body/p[3]")
    }

    func testSectionScrubCommitClampsToValidSpineIndexes() {
        XCTAssertEqual(EPUBSectionScrub.commitTarget(value: 3, spineCount: 10), 3)
        XCTAssertEqual(EPUBSectionScrub.commitTarget(value: -2, spineCount: 10), 0)
        XCTAssertEqual(EPUBSectionScrub.commitTarget(value: 25, spineCount: 10), 9)
        XCTAssertEqual(EPUBSectionScrub.commitTarget(value: 9.6, spineCount: 10), 9)
        XCTAssertEqual(EPUBSectionScrub.commitTarget(value: 5, spineCount: 0), 0)
    }

    func testReleasedSectionScrubHoldsTheSliderUntilTheSectionLoads() {
        // Dragging shows the preview; after release the slider stays on the
        // requested section until it is presented, instead of springing back.
        XCTAssertEqual(EPUBSectionScrub.sliderValue(preview: 20.4, pending: nil, current: 13), 20.4)
        XCTAssertEqual(EPUBSectionScrub.sliderValue(preview: nil, pending: 20, current: 13), 20)
        XCTAssertEqual(EPUBSectionScrub.sliderValue(preview: nil, pending: nil, current: 20), 20)
        // A new drag takes over from a section still loading.
        XCTAssertEqual(EPUBSectionScrub.sliderValue(preview: 5, pending: 20, current: 13), 5)
    }

    func testTopBarTitleIsTheCurrentContentsEntry() {
        let toc = [
            EPUBTableOfContentsItem(title: "Book One", part: nil, page: 2, children: [
                EPUBTableOfContentsItem(title: "Chapter 1", part: nil, page: 3),
                EPUBTableOfContentsItem(title: "Chapter 2", part: nil, page: 6)
            ]),
            EPUBTableOfContentsItem(title: "Appendix", part: nil, page: 30)
        ]
        let title = { (spine: Int) in
            EPUBSectionSelection.currentTitle(in: toc, currentSpine: spine, currentLocator: nil)
        }
        // Before the first entry (cover, title page) there is no section title.
        XCTAssertNil(title(0))
        XCTAssertEqual(title(2), "Book One")
        XCTAssertEqual(title(3), "Chapter 1")
        // A chapter that spans several sections keeps its title.
        XCTAssertEqual(title(5), "Chapter 1")
        XCTAssertEqual(title(29), "Chapter 2")
        XCTAssertEqual(title(31), "Appendix")
        XCTAssertNil(EPUBSectionSelection.currentTitle(in: [], currentSpine: 4, currentLocator: nil))
    }

    func testTopBarShowsTheSectionOverTheBookAndNeverRepeatsALine() {
        XCTAssertEqual(
            ReaderTitleLines.epub(sectionTitle: "Chapter 3", bookTitle: "Dune Messiah", seriesTitle: "Dune Messiah"),
            ReaderTitleLines(primary: "Chapter 3", secondary: "Dune Messiah")
        )
        // Without a section title, a book named like its series appears once.
        let unnamed = ReaderTitleLines.epub(sectionTitle: nil, bookTitle: "Dune Messiah", seriesTitle: "Dune Messiah")
        XCTAssertEqual(unnamed.primary, "Dune Messiah")
        XCTAssertNil(unnamed.secondary)
        XCTAssertEqual(
            ReaderTitleLines.epub(sectionTitle: "  ", bookTitle: "SAO Progressive 6", seriesTitle: "SAO Progressive"),
            ReaderTitleLines(primary: "SAO Progressive 6", secondary: "SAO Progressive")
        )
        XCTAssertNil(ReaderTitleLines.epub(sectionTitle: "dune messiah", bookTitle: "Dune Messiah", seriesTitle: "x").secondary)
        XCTAssertEqual(
            ReaderTitleLines.image(seriesTitle: "Fairy Dance", bookTitle: "Chapter 003"),
            ReaderTitleLines(primary: "Fairy Dance", secondary: "Chapter 003")
        )
        XCTAssertNil(ReaderTitleLines.image(seriesTitle: "Oneshot", bookTitle: "Oneshot").secondary)
        // Server names with stray spaces still count as repeats.
        XCTAssertEqual(
            ReaderTitleLines.image(seriesTitle: "Oneshot ", bookTitle: " Oneshot"),
            ReaderTitleLines(primary: "Oneshot", secondary: nil)
        )
        // An empty first line is replaced by the second.
        XCTAssertEqual(
            ReaderTitleLines.image(seriesTitle: "  ", bookTitle: "Chapter 003"),
            ReaderTitleLines(primary: "Chapter 003", secondary: nil)
        )
    }

    func testCustomResourceURLRoundTripsWithoutCredential() throws {
        let remote = URL(string: "https://kavita.example.com/api/Book/5/book-resources?file=font.woff2")!
        let custom = EPUBDocumentBuilder.customResourceURL(for: remote)
        XCTAssertEqual(EPUBDocumentBuilder.remoteURL(from: custom), remote)
    }

    func testResourceSanitizerRejectsCrossOriginAndExecutableURLs() {
        let baseURL = URL(string: "https://kavita.example.com")!
        XCTAssertNil(EPUBResourceReference.sanitized("https://evil.example.com/payload.js", relativeTo: baseURL))
        XCTAssertNil(EPUBResourceReference.sanitized("javascript:alert(1)", relativeTo: baseURL))
        let safe = EPUBResourceReference.sanitized(
            "/api/Book/5/book-resources?apiKey=secret&file=style.css",
            relativeTo: baseURL
        )
        XCTAssertEqual(safe?.query, "file=style.css")

        let kavitaPath = EPUBResourceReference.sanitized(
            "//kavita.example.com/api/book/156/book-resources?apiKey=secret&file=..%2FImages%2FCover.jpg",
            relativeTo: baseURL
        )
        XCTAssertEqual(
            kavitaPath.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.percentEncodedQuery },
            "file=..%2FImages%2FCover.jpg"
        )
    }

    func testResourceMIMETypeUsesKavitaFileQuery() throws {
        let remote = try XCTUnwrap(URL(
            string: "https://kavita.example.com/api/book/156/book-resources?file=..%2FImages%2FCover.jpg"
        ))
        XCTAssertEqual(EPUBDocumentBuilder.resourceMIMEType(for: remote), "image/jpeg")

        let font = try XCTUnwrap(URL(
            string: "https://kavita.example.com/api/book/156/book-resources?file=Fonts%2Freader.woff2"
        ))
        XCTAssertEqual(EPUBDocumentBuilder.resourceMIMEType(for: font), "font/woff2")
    }

    func testLegacyBackgroundDescriptorDefaultsToImagePage() throws {
        let serverID = ServerID()
        let current = DownloadTaskDescriptor(serverID: serverID, bookID: "book", page: 4)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(current)) as? [String: Any]
        )
        object.removeValue(forKey: "kind")
        object.removeValue(forKey: "resourceURL")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let descriptor = try JSONDecoder().decode(DownloadTaskDescriptor.self, from: legacy)
        XCTAssertEqual(descriptor.kind, .imagePage)
        XCTAssertEqual(descriptor.page, 4)
        XCTAssertNil(descriptor.resourceURL)
    }

    func testEPUBDownloadDescriptorsRoundTripAsBackgroundTaskKinds() throws {
        let serverID = ServerID()
        let spine = DownloadTaskDescriptor(serverID: serverID, bookID: "book", spine: 7)
        let resource = DownloadTaskDescriptor(
            serverID: serverID,
            bookID: "book",
            resourceURL: "https://kavita.example.com/api/book/1/book-resources?file=cover.jpg"
        )
        let decodedSpine = try JSONDecoder().decode(
            DownloadTaskDescriptor.self,
            from: JSONEncoder().encode(spine)
        )
        let decodedResource = try JSONDecoder().decode(
            DownloadTaskDescriptor.self,
            from: JSONEncoder().encode(resource)
        )
        XCTAssertEqual(decodedSpine.kind, .epubSpine)
        XCTAssertEqual(decodedSpine.page, 7)
        XCTAssertEqual(decodedResource.kind, .epubResource)
        XCTAssertNotNil(decodedResource.resourceURL)
        XCTAssertFalse(BackgroundDownloadCoordinator.sessionIdentifier.isEmpty)
    }

    func testOfflineManifestRequiresAllSpinesAndResources() {
        var manifest = EPUBPackageManifest(
            bookID: "book",
            contentRevision: "revision",
            spineCount: 2,
            tableOfContents: [],
            resourceFiles: ["https://example.com/resource": "resource"],
            completedSpineIndexes: [0],
            completedResourceURLs: []
        )
        XCTAssertFalse(manifest.isComplete)
        manifest.completedSpineIndexes.insert(1)
        XCTAssertFalse(manifest.isComplete)
        manifest.completedResourceURLs.insert("https://example.com/resource")
        XCTAssertTrue(manifest.isComplete)
    }

    func testEPUBLastSectionDoesNotImplyCompletion() throws {
        for sectionCount in [1, 5] {
            let book = completionBook(sections: sectionCount)
            let partial = ReadingCheckpoint(book: book, zeroBasedPage: sectionCount - 1,
                completed: false, epubLocator: "//body/main[1]/p[2]")
            XCTAssertEqual(partial.page, sectionCount)
            XCTAssertFalse(partial.completed)
            let restored = try JSONDecoder().decode(ReadingCheckpoint.self, from: JSONEncoder().encode(partial))
            XCTAssertFalse(restored.completed)
            XCTAssertEqual(restored.epubLocator, partial.epubLocator)
            XCTAssertTrue(ReadingCheckpoint(book: book, zeroBasedPage: sectionCount - 1, completed: true).completed)
        }
        let image = completionBook(sections: 5, kind: .images)
        XCTAssertTrue(ReadingCheckpoint(book: image, zeroBasedPage: 4).completed)
    }

    func testFinalSpreadRequiresReadingEndOrExplicitForwardBoundary() {
        var state = EPUBCompletionState()
        XCTAssertFalse(state.isComplete(spine: 4, spineCount: 5, percentage: 0))
        XCTAssertFalse(state.isComplete(spine: 4, spineCount: 5, percentage: 0.5))
        XCTAssertFalse(state.isComplete(spine: 3, spineCount: 5, percentage: 1))
        XCTAssertTrue(state.isComplete(spine: 4, spineCount: 5, percentage: 1))
        state.confirmBoundary(next: false, spine: 4, spineCount: 5)
        XCTAssertFalse(state.isComplete(spine: 4, spineCount: 5, percentage: 0))
        state.confirmBoundary(next: true, spine: 3, spineCount: 5)
        XCTAssertFalse(state.isComplete(spine: 4, spineCount: 5, percentage: 0))
        state.confirmBoundary(next: true, spine: 4, spineCount: 5)
        // Layout-only reports retain confirmation, even with a zero scroll range.
        XCTAssertTrue(state.isComplete(spine: 4, spineCount: 5, percentage: 0))
        state.readingPositionChanged()
        XCTAssertFalse(state.isComplete(spine: 4, spineCount: 5, percentage: 0.5))
        var singleSection = EPUBCompletionState()
        XCTAssertFalse(singleSection.isComplete(spine: 0, spineCount: 1, percentage: 0))
        singleSection.confirmBoundary(next: true, spine: 0, spineCount: 1)
        XCTAssertTrue(singleSection.isComplete(spine: 0, spineCount: 1, percentage: 0))
        XCTAssertFalse(singleSection.isComplete(spine: 0, spineCount: 0, percentage: 1))
    }

    @MainActor
    func testPartialFinalEPUBCheckpointRemainsIncompleteInOfflineQueue() throws {
        let coordinator = ProgressCoordinator(modelContainer: try AppModelContainer.make(inMemory: true))
        let book = completionBook(sections: 5)
        coordinator.recordOffline(ReadingCheckpoint(book: book, zeroBasedPage: 4,
            epubLocator: "//body/main[1]/p[2]"))
        XCTAssertFalse(try XCTUnwrap(coordinator.pendingCheckpoint(for: book.key)).completed)
        XCTAssertFalse(try XCTUnwrap(coordinator.savedCheckpoint(for: book.key)).completed)
        coordinator.recordOffline(ReadingCheckpoint(book: book, zeroBasedPage: 4,
            completed: true, epubLocator: "//body/main[1]/p[24]"))
        XCTAssertTrue(try XCTUnwrap(coordinator.pendingCheckpoint(for: book.key)).completed)
        XCTAssertTrue(try XCTUnwrap(coordinator.savedCheckpoint(for: book.key)).completed)
    }

    private func completionBook(sections: Int, kind: BookContentKind = .epub) -> Book {
        let server = ServerID()
        return Book(key: BookKey(serverID: server, remoteID: "final-section"),
            seriesKey: SeriesKey(serverID: server, remoteID: "series"), title: "Completion fixture",
            number: "1", numberSort: 1, sizeBytes: 0, fileHash: "fixture",
            mediaType: kind == .epub ? "application/epub+zip" : "application/zip",
            pageCount: sections, readPage: nil, completed: false,
            readProgressModifiedAt: nil, lastModified: nil, contentKind: kind)
    }

    func testEPUBLocatorRoundTripsThroughCheckpoint() throws {
        let book = Book(
            key: BookKey(serverID: ServerID(), remoteID: "chapter"),
            seriesKey: SeriesKey(serverID: ServerID(), remoteID: "series"),
            title: "EPUB",
            number: "1",
            numberSort: 1,
            sizeBytes: 0,
            fileHash: "revision",
            mediaType: "application/epub+zip",
            pageCount: 5,
            readPage: nil,
            completed: false,
            readProgressModifiedAt: nil,
            lastModified: nil,
            contentKind: .epub
        )
        let checkpoint = ReadingCheckpoint(book: book, zeroBasedPage: 2, epubLocator: "//body/main[1]/p[4]")
        let decoded = try JSONDecoder().decode(ReadingCheckpoint.self, from: JSONEncoder().encode(checkpoint))
        XCTAssertEqual(decoded.page, 3)
        XCTAssertEqual(decoded.epubLocator, "//body/main[1]/p[4]")
    }

    @MainActor
    func testPagedLocatorOpensTheColumnPageContainingTheTarget() async throws {
        let fragment = (1...80).map { "<p id='p\($0)'>Paragraph \($0). " + String(repeating: "Reading across columns. ", count: 12) + "</p>" }.joined()
        let prepared = EPUBDocumentBuilder.prepare(
            fragment: fragment,
            preferences: EPUBReaderPreferences(mode: .paged),
            baseURL: URL(string: "https://kavita.example.com")!
        )
        let handler = EPUBTestScriptMessageHandler()
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(handler, name: "readerEvent")
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700), configuration: configuration)
        // Match the reader's visible hosting: an off-window WKWebView can
        // defer scroll restoration even after its JavaScript has returned.
        let window = UIWindow(frame: webView.frame)
        window.addSubview(webView)
        window.isHidden = false
        defer { window.isHidden = true }
        let loaded = expectation(description: "Paged locator fixture loaded")
        let delegate = EPUBTestNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(prepared.html, baseURL: URL(string: "about:blank"))
        await fulfillment(of: [loaded], timeout: Self.webViewLoadTimeout)
        try await waitForViewport(webView, width: 390)
        for locator in ["\"p41\"", "\"//body/main[1]/p[57]\""] {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                webView.callAsyncJavaScript(
                    EPUBRenderReadiness.script(restoration: EPUBReaderScriptTesting.observationScript(
                        locatorJSON: locator, isPaged: true)),
                    arguments: [:], in: nil, in: .page
                ) { result in
                    continuation.resume(with: result.map { _ in () })
                }
            }
            let target = locator.contains("p41") ? "p41" : "p57"
            let result = try await webView.evaluateJavaScript("""
            (() => { const root = document.scrollingElement; const r = document.getElementById('\(target)').getBoundingClientRect();
              return [root.scrollLeft, root.clientWidth, r.left, root.scrollWidth, document.querySelector('.book-content').scrollWidth]; })()
            """) as? [NSNumber]
            let values = try XCTUnwrap(result).map(\.doubleValue)
            XCTAssertGreaterThan(values[0], 0, "The target is beyond the first page: \(values)")
            XCTAssertEqual(values[0].truncatingRemainder(dividingBy: values[1]), 0, accuracy: 1)
            XCTAssertGreaterThanOrEqual(values[2], -1)
            XCTAssertLessThan(values[2], values[1], "The restored page shows the target's start")
        }
    }

    private var classStyledFragment: String {
        """
        <div class=" "><style>.book-content .tx{font-size:small;text-align:justify;text-indent:1em;margin-top:0.5em}\
        .book-content .tx1{font-size:small;text-align:justify;text-indent:0}\
        .book-content .ct{font-size:large;text-align:center}.book-content .note{font-size:12px}</style>
        <div class="ct"><b>1</b></div>
        <div class="tx1">When Elena told people she was a vampire hunter, their first reaction was a gasp.</div>
        """ + (1...8).map { "<div class=\"tx\" id=\"t\($0)\">Paragraph \($0) of body text set with a class.</div>" }.joined()
            + "<div class=\"note\">A note.</div></div>"
    }

    func testClassStyledBodyTextIsTreatedAsParagraphsAndFixedSizesScale() {
        let result = EPUBTypographyNormalizer.normalize(classStyledFragment)
        XCTAssertEqual(result.paragraphClasses, ["tx", "tx1"])
        XCTAssertTrue(result.fragment.contains(".book-content .tx{font-size:1.0rem"))
        // Headings keep their proportion to the body: large (18px) / small (13px).
        XCTAssertTrue(result.fragment.contains(".book-content .ct{font-size:1.3846rem"))
        XCTAssertTrue(result.fragment.contains(".book-content .note{font-size:0.9231rem"))
        XCTAssertTrue(result.fragment.contains("Paragraph 8 of body text"))
        // Documents without class-styled text are left alone.
        let plain = "<p>Just a paragraph.</p><p>And another.</p>"
        XCTAssertEqual(EPUBTypographyNormalizer.normalize(plain), .init(fragment: plain, paragraphClasses: []))
        XCTAssertEqual(EPUBTypographyNormalizer.pixels(for: "12pt"), 16)
        XCTAssertNil(EPUBTypographyNormalizer.pixels(for: "1.2em"))
    }

    @MainActor
    func testReaderTypographyReachesClassStyledBodyText() async throws {
        let prepared = EPUBDocumentBuilder.prepare(
            fragment: classStyledFragment,
            preferences: EPUBReaderPreferences(
                mode: .scrolling, fontSize: 22, lineHeight: 1.8, textAlignment: .left, paragraphStyle: .margin
            ),
            baseURL: URL(string: "https://kavita.example.com")!
        )
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        let loaded = expectation(description: "Class-styled fixture loaded")
        let delegate = EPUBTestNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(
            EPUBContentInsets(top: 62, bottom: 34).applied(to: prepared.html),
            baseURL: URL(string: "about:blank")
        )
        await fulfillment(of: [loaded], timeout: Self.webViewLoadTimeout)
        let result = try await webView.evaluateJavaScript("""
        (() => { const tx = getComputedStyle(document.getElementById('t3'));
          const ct = getComputedStyle(document.querySelector('.ct'));
          const content = getComputedStyle(document.querySelector('.book-content'));
          return {size: parseFloat(tx.fontSize), line: parseFloat(tx.lineHeight), align: tx.textAlign,
                  indent: parseFloat(tx.textIndent), heading: parseFloat(ct.fontSize), headingAlign: ct.textAlign,
                  top: parseFloat(content.paddingTop), bottom: parseFloat(content.paddingBottom)}; })()
        """) as? [String: Any]
        let values = try XCTUnwrap(result)
        XCTAssertEqual(values["size"] as? Double ?? 0, 22, accuracy: 0.5)
        XCTAssertEqual(values["line"] as? Double ?? 0, 22 * 1.8, accuracy: 1)
        XCTAssertEqual(values["align"] as? String, "left")
        XCTAssertEqual(values["indent"] as? Double ?? -1, 0, accuracy: 0.5)
        XCTAssertEqual(values["heading"] as? Double ?? 0, 22 * 18 / 13, accuracy: 0.5)
        XCTAssertEqual(values["headingAlign"] as? String, "center", "Centred headings are untouched")
        // Text clears the Dynamic Island and home indicator.
        XCTAssertEqual(values["top"] as? Double ?? 0, 62, accuracy: 0.5)
        XCTAssertEqual(values["bottom"] as? Double ?? 0, 34, accuracy: 0.5)
    }

    func testSafeAreaInsetsLoadWithTheDocumentAndUpdateLater() {
        let insets = EPUBContentInsets(top: 61.6, bottom: 34)
        let html = insets.applied(to: "<html><head><style></style></head><body></body></html>")
        XCTAssertTrue(html.contains("--tsundoku-safe-top:62px;--tsundoku-safe-bottom:34px"))
        XCTAssertTrue(insets.updateScript.contains("'--tsundoku-safe-top','62px'"))
        XCTAssertEqual(EPUBContentInsets(top: 0, bottom: 0).applied(to: "<p>No head</p>"), "<p>No head</p>")
    }

    func testKavitaInternalLinksResolveToTheirSectionAndPart() {
        XCTAssertEqual(
            EPUBLinkHitTest.action(for: ["page": "4", "part": "chapter-4", "href": "#"]),
            .navigate(.section(spine: 4, part: "chapter-4"))
        )
        XCTAssertEqual(
            EPUBLinkHitTest.action(for: ["page": " 2 ", "part": NSNull(), "href": "#"]),
            .navigate(.section(spine: 2, part: nil))
        )
        XCTAssertEqual(
            EPUBLinkHitTest.action(for: ["page": NSNull(), "part": NSNull(), "href": "#note%201"]),
            .navigate(.anchor("note 1"))
        )
        XCTAssertEqual(
            EPUBLinkHitTest.action(for: ["page": NSNull(), "part": NSNull(), "href": "https://example.com"]),
            .external
        )
    }

    func testChapterHeadingLinksOutsideTheReadingOrderOpenSections() {
        // Publisher contents pages are often not spine items, so Kavita leaves
        // their links relative. Those headings lead to Tsundoku's Sections list.
        XCTAssertEqual(
            EPUBLinkHitTest.action(for: ["page": NSNull(), "part": NSNull(), "href": "../Text/toc.xhtml"]),
            .navigate(.tableOfContents)
        )
    }

    func testPlaceholderAnchorsAndPlainTextStayOrdinaryTaps() {
        XCTAssertNil(EPUBLinkHitTest.action(for: nil))
        XCTAssertNil(EPUBLinkHitTest.action(for: ["page": NSNull(), "part": NSNull(), "href": "#"]))
        XCTAssertNil(EPUBLinkHitTest.action(for: ["page": NSNull(), "part": NSNull(), "href": "javascript:void(0)"]))
        XCTAssertNil(EPUBLinkHitTest.action(for: ["page": "-1", "part": NSNull(), "href": ""]))
    }

    @MainActor
    func testTappingARenderedKavitaLinkFindsItsDestination() async throws {
        let fragment = """
        <h1><a href="javascript:void(0)" kavita-page="2" kavita-part="contents">Chapter One</a></h1>
        <p id="body">Body text that is not a link.</p>
        """
        let prepared = EPUBDocumentBuilder.prepare(
            fragment: fragment,
            preferences: EPUBReaderPreferences(mode: .scrolling),
            baseURL: URL(string: "https://kavita.example.com")!
        )
        XCTAssertTrue(prepared.html.contains("kavita-page=\"2\""))
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700), configuration: configuration)
        let loaded = expectation(description: "Link fixture loaded")
        let delegate = EPUBTestNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(prepared.html, baseURL: URL(string: "about:blank"))
        await fulfillment(of: [loaded], timeout: Self.webViewLoadTimeout)

        func center(of selector: String) async throws -> CGPoint {
            let value = try await webView.evaluateJavaScript("""
            (() => { const r = document.querySelector('\(selector)').getBoundingClientRect();
              return [r.left + Math.min(20, r.width / 2), r.top + r.height / 2]; })()
            """) as? [NSNumber]
            let point = try XCTUnwrap(value)
            return CGPoint(x: point[0].doubleValue, y: point[1].doubleValue)
        }

        let heading = try await center(of: "h1 a")
        let link = try await webView.evaluateJavaScript(EPUBLinkHitTest.script(x: heading.x, y: heading.y))
        XCTAssertEqual(
            EPUBLinkHitTest.action(for: link as? [String: Any]),
            .navigate(.section(spine: 2, part: "contents"))
        )

        let text = try await center(of: "#body")
        let plain = try await webView.evaluateJavaScript(EPUBLinkHitTest.script(x: text.x, y: text.y))
        XCTAssertNil(EPUBLinkHitTest.action(for: plain as? [String: Any]))

        try await webView.evaluateJavaScript("getSelection().selectAllChildren(document.querySelector('#body'))")
        let selected = try await webView.evaluateJavaScript(EPUBLinkHitTest.script(x: heading.x, y: heading.y))
        XCTAssertEqual(EPUBLinkHitTest.action(for: selected as? [String: Any]), .selection)
    }

    @MainActor
    func testElementIDLocatorRestoresTableOfContentsTarget() async throws {
        let fragment = """
        <div style="height:2400px">Opening pages</div>
        <h2 id="part-two">Part Two</h2>
        <div style="height:2400px">More text</div>
        """
        let prepared = EPUBDocumentBuilder.prepare(
            fragment: fragment,
            preferences: EPUBReaderPreferences(mode: .scrolling),
            baseURL: URL(string: "https://kavita.example.com")!
        )
        let handler = EPUBTestScriptMessageHandler()
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(handler, name: "readerEvent")
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 700), configuration: configuration)
        let loaded = expectation(description: "Locator fixture loaded")
        let delegate = EPUBTestNavigationDelegate { loaded.fulfill() }
        webView.navigationDelegate = delegate
        webView.loadHTMLString(prepared.html, baseURL: URL(string: "about:blank"))
        await fulfillment(of: [loaded], timeout: Self.webViewLoadTimeout)
        try await waitForViewport(webView, width: 390)

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            webView.callAsyncJavaScript(
                EPUBRenderReadiness.script(restoration: EPUBReaderScriptTesting.observationScript(
                    locatorJSON: "\"part-two\"", isPaged: false)),
                arguments: [:], in: nil, in: .page
            ) { result in
                continuation.resume(with: result.map { _ in () })
            }
        }
        let top = try await webView.evaluateJavaScript(
            "document.getElementById('part-two').getBoundingClientRect().top"
        ) as? NSNumber
        XCTAssertEqual(try XCTUnwrap(top).doubleValue, 0, accuracy: 2)
    }
}

/// Under a busy full-suite run the WebContent process can lay a page out
/// before it learns the WebView's size. Real restores run after that.
@MainActor
private func waitForViewport(_ webView: WKWebView, width: CGFloat) async throws {
    let height = webView.frame.height
    var stableSamples = 0
    for _ in 0..<60 {
        let value = try await webView.evaluateJavaScript("[window.innerWidth, window.innerHeight]") as? [NSNumber]
        let matches = value.map { abs($0[0].doubleValue - width) < 1 && abs($0[1].doubleValue - height) < 1 } ?? false
        stableSamples = matches ? stableSamples + 1 : 0
        // Two matching samples in a row: the size has settled.
        if stableSamples >= 2 { return }
        try await Task.sleep(for: .milliseconds(50))
    }
}

@MainActor
private final class EPUBTestNavigationDelegate: NSObject, WKNavigationDelegate {
    private let completion: () -> Void

    init(completion: @escaping () -> Void) {
        self.completion = completion
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        completion()
    }
}

@MainActor
private final class EPUBTestScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private(set) var messages: [[String: Any]] = []

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        messages.append(body)
    }
}

private actor EPUBResourceLoadCounter {
    private(set) var value = 0
    func increment() { value += 1 }
}
