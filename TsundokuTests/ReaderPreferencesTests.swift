import Foundation
import SwiftData
import Testing
@testable import Tsundoku

struct ReaderPreferencesTests {
    @Test func edgeTurnsDefaultOnAndCanBeDisabledPerSeries() throws {
        let legacy = Data(#"{"doubleTapToAdvance":true}"#.utf8)
        var manga = try JSONDecoder().decode(ReaderPreferences.self, from: legacy)
        var book = try JSONDecoder().decode(EPUBReaderPreferences.self, from: legacy)
        #expect(manga.edgeTapPageTurns && book.edgeTapPageTurns)
        #expect(ReaderPreferences().edgeTapPageTurns && EPUBReaderPreferences().edgeTapPageTurns)
        manga.edgeTapPageTurns = false
        book.edgeTapPageTurns = false
        try checkSeriesGesture(manga, defaults: ReaderPreferences())
        try checkSeriesGesture(book, defaults: EPUBReaderPreferences())
    }

    @Test func doubleTapIsOptInAndOnlyAdvancesInVerticalModes() throws {
        let legacy = Data("{}".utf8)
        var manga = try JSONDecoder().decode(ReaderPreferences.self, from: legacy)
        var book = try JSONDecoder().decode(EPUBReaderPreferences.self, from: legacy)
        #expect(!manga.doubleTapToAdvance && !book.doubleTapToAdvance)
        manga.doubleTapToAdvance = true
        book.doubleTapToAdvance = true
        for mode in ReaderMode.allCases {
            manga.mode = mode
            #expect(manga.advancesOnDoubleTap == (mode == .verticalContinuous))
        }
        for mode in EPUBReaderMode.allCases {
            book.mode = mode
            #expect(book.advancesOnDoubleTap == (mode == .scrolling))
        }
        try checkSeriesGesture(manga, defaults: ReaderPreferences())
        try checkSeriesGesture(book, defaults: EPUBReaderPreferences())
    }

    private func checkSeriesGesture<P: ScopedReaderPreferences>(_ draft: P, defaults: P) throws {
        var global = defaults
        var overrides = ReaderPreferenceOverrides(defaults: defaults)
        overrides.save(draft, comparedTo: defaults, scope: .series, defaults: &global)
        let data = try JSONEncoder().encode(overrides)
        let saved = try JSONDecoder().decode(ReaderPreferenceOverrides<P>.self, from: data)
        #expect(saved.applying(to: global) == draft)
        #expect(global == defaults)
    }

    @MainActor
    @Test func recentStatisticsSyncIndependentlyOfReaderSettings() throws {
        let cloud = TestReaderSettingsCloud()
        let suite = "RecentStats.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let phone = AppState(modelContainer: try AppModelContainer.make(inMemory: true),
                             defaults: defaults, readerSettingsCloud: cloud)
        let pad = AppState(modelContainer: try AppModelContainer.make(inMemory: true),
                           defaults: defaults, readerSettingsCloud: cloud)
        #expect(!phone.syncsReaderSettings)
        #expect(phone.reconcileRecentStatistics(publish: true, force: true))
        #expect(cloud.values.isEmpty)
        let now = Date.now
        phone.readingStatisticsBuckets = [.init(id: "phone", day: now, deviceID: "one", pages: 21,
                                                modifiedAt: now, hourlyPages: ["9": 21])]
        pad.readingStatisticsBuckets = [.init(id: "tablet", day: now, deviceID: "two", pages: 5, modifiedAt: now)]
        #expect(phone.reconcileRecentStatistics(publish: true, force: true))
        #expect(pad.reconcileRecentStatistics(publish: true))
        phone.readerSettingsCloudDidChange(Notification(name: NSUbiquitousKeyValueStore.didChangeExternallyNotification))
        #expect(phone.readingStatisticsBuckets.map(\.pages) == [21, 5])
        #expect(phone.readingStatisticsBuckets.first?.hourlyPages == ["9": 21])
        #expect(pad.readingStatisticsBuckets.first?.hourlyPages == nil)
        #expect(cloud.values.count == 1)
    }

    @Test func editedPageShapingSettingsRelayoutTheOpenReader() {
        let base = ReaderPreferences(mode: .verticalContinuous)
        var gap = base; gap.pageGap = 20
        var wide = base; wide.widePagePolicy = .split
        var crop = base; crop.cropPolicy = .automatic
        var cover = base; cover.keepsCoverSingle.toggle()
        var brightness = base; brightness.brightness = 0.5
        var statusBar = base; statusBar.showsStatusBar.toggle()

        for changed in [gap, wide, crop, cover] {
            #expect(ReaderLivePreferencePolicy.requiresRelayout(from: base, to: changed))
        }
        for changed in [base, brightness, statusBar] {
            #expect(!ReaderLivePreferencePolicy.requiresRelayout(from: base, to: changed))
        }

        // A gap change alone keeps the cells; anything else reloads them.
        #expect(ReaderLivePreferencePolicy.onlyGapChanged(from: base, to: gap))
        var gapAndBrightness = gap; gapAndBrightness.brightness = 0.4
        #expect(ReaderLivePreferencePolicy.onlyGapChanged(from: base, to: gapAndBrightness))
        var gapAndCrop = gap; gapAndCrop.cropPolicy = .automatic
        #expect(!ReaderLivePreferencePolicy.onlyGapChanged(from: base, to: gapAndCrop))
        #expect(!ReaderLivePreferencePolicy.onlyGapChanged(from: base, to: brightness))
    }

    @Test func saveScopePromptNamesTheSeriesAndTheDefaultsItWouldChange() {
        let message = ReaderSettingsSaveScopePrompt.message(seriesTitle: "One Piece", defaultsTitle: "Manga & Comics defaults")
        #expect(message.contains("\u{201C}One Piece\u{201D}"))
        #expect(message.contains("Manga & Comics defaults"))
        #expect(ReaderSettingsSaveScopePrompt.title == "Apply these settings to…")
    }

    @Test func screentoneUsesStripedProgressAndAShadowlessSyncToast() {
        #expect(AppThemeID.screentone.progressFillStyle == .striped)
        #expect(!AppThemeID.screentone.showsProgressToastShadow)

        for theme in AppThemeID.allCases where theme != .screentone {
            #expect(theme.progressFillStyle == .solid)
            #expect(theme.showsProgressToastShadow)
        }
    }

    @Test func olderAppearanceSettingsDecodeWithCompatibleDefaults() throws {
        let data = Data(#"{"theme":"screentone"}"#.utf8)
        let settings = try JSONDecoder().decode(AppAppearanceSettings.self, from: data)

        #expect(settings.theme == .screentone)
        #expect(settings.appearance == .system)
    }

    @MainActor
    @Test func appThemePersistsAcrossRelaunches() throws {
        let suiteName = "AppThemePersistenceTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let container = try AppModelContainer.make(inMemory: true)
        let firstState = AppState(modelContainer: container, credentials: CredentialStore(), defaults: defaults)

        firstState.setAppTheme(.kissa)
        firstState.setAppAppearance(.dark)

        let relaunchedState = AppState(modelContainer: container, credentials: CredentialStore(), defaults: defaults)
        #expect(relaunchedState.appAppearanceSettings == AppAppearanceSettings(theme: .kissa, appearance: .dark))
    }

    @MainActor
    @Test func appThemeSyncsThroughCloudBackedPreferenceStore() throws {
        let firstSuiteName = "AppThemeFirstDeviceTests.\(UUID().uuidString)"
        let secondSuiteName = "AppThemeSecondDeviceTests.\(UUID().uuidString)"
        let firstDefaults = try #require(UserDefaults(suiteName: firstSuiteName))
        let secondDefaults = try #require(UserDefaults(suiteName: secondSuiteName))
        defer {
            firstDefaults.removePersistentDomain(forName: firstSuiteName)
            secondDefaults.removePersistentDomain(forName: secondSuiteName)
        }
        let container = try AppModelContainer.make(inMemory: true)
        let firstDevice = AppState(modelContainer: container, credentials: CredentialStore(), defaults: firstDefaults)

        firstDevice.setAppTheme(.spectrum)
        firstDevice.setAppAppearance(.light)
        let secondDevice = AppState(modelContainer: container, credentials: CredentialStore(), defaults: secondDefaults)

        #expect(secondDevice.appAppearanceSettings == AppAppearanceSettings(theme: .spectrum, appearance: .light))
        let records = try container.mainContext.fetch(FetchDescriptor<PreferenceRecord>())
        #expect(records.contains { $0.id == "appAppearance.global.v1" })

        secondDevice.setAppAppearanceSync(false)
        secondDevice.setAppTheme(.kissa)
        firstDevice.refreshAppAppearanceSettings()
        #expect(firstDevice.appAppearanceSettings.theme == .spectrum)
        firstDevice.setAppAppearance(.dark)
        secondDevice.refreshAppAppearanceSettings()
        #expect(secondDevice.appAppearanceSettings == AppAppearanceSettings(theme: .kissa, appearance: .light))
        let relaunched = AppState(modelContainer: container, defaults: secondDefaults)
        #expect(!relaunched.syncsAppAppearance)
        #expect(relaunched.appAppearanceSettings.theme == .kissa)
        relaunched.setAppAppearanceSync(true)
        #expect(relaunched.appAppearanceSettings == AppAppearanceSettings(theme: .spectrum, appearance: .dark))
    }

    @MainActor
    @Test func appearanceUsesKeychainWhenCloudKitHasNotDeliveredPreferences() async throws {
        let phoneSuite = "AppearanceMirrorPhone.\(UUID())"
        let tabletSuite = "AppearanceMirrorTablet.\(UUID())"
        let phoneDefaults = try #require(UserDefaults(suiteName: phoneSuite))
        let tabletDefaults = try #require(UserDefaults(suiteName: tabletSuite))
        defer {
            phoneDefaults.removePersistentDomain(forName: phoneSuite)
            tabletDefaults.removePersistentDomain(forName: tabletSuite)
        }
        // Separate SwiftData stores model two devices identified by the same iCloud Keychain.
        let phoneStore = try AppModelContainer.make(inMemory: true)
        let tabletStore = try AppModelContainer.make(inMemory: true)
        let phone = AppState(modelContainer: phoneStore, defaults: phoneDefaults)
        let tablet = AppState(modelContainer: tabletStore, defaults: tabletDefaults)
        let mirror = InMemoryAppAppearanceMirror()

        await tablet.reconcileAppAppearanceMirror(using: mirror)
        #expect(await mirror.snapshot == nil)
        phone.setAppTheme(.kissa)
        phone.setAppAppearance(.dark)
        await phone.reconcileAppAppearanceMirror(using: mirror)
        #expect(tablet.appAppearanceSettings == AppAppearanceSettings())
        await tablet.reconcileAppAppearanceMirror(using: mirror)
        #expect(tablet.appAppearanceSettings == AppAppearanceSettings(theme: .kissa, appearance: .dark))
        #expect(try tabletStore.mainContext.fetch(FetchDescriptor<PreferenceRecord>())
            .contains { $0.id == "appAppearance.global.v1" })

        tablet.setAppAppearanceSync(false)
        tablet.setAppTheme(.screentone)
        await tablet.reconcileAppAppearanceMirror(using: mirror)
        #expect(await mirror.snapshot?.settings.theme == .kissa)
        phone.setAppTheme(.spectrum)
        await phone.reconcileAppAppearanceMirror(using: mirror)
        await tablet.reconcileAppAppearanceMirror(using: mirror)
        #expect(tablet.appAppearanceSettings.theme == .screentone)

        tablet.setAppAppearanceSync(true)
        await tablet.reconcileAppAppearanceMirror(using: mirror)
        #expect(tablet.appAppearanceSettings == AppAppearanceSettings(theme: .spectrum, appearance: .dark))
        let restored = AppState(modelContainer: tabletStore, defaults: tabletDefaults)
        #expect(restored.appAppearanceSettings == tablet.appAppearanceSettings)
    }

    @Test func decodesOlderPreferencesWithoutResettingSavedMode() throws {
        let data = Data(#"{"mode":"verticalContinuous","brightness":0.7}"#.utf8)
        let preferences = try JSONDecoder().decode(ReaderPreferences.self, from: data)

        #expect(preferences.mode == .verticalContinuous)
        #expect(preferences.brightness == 0.7)
        #expect(preferences.spreadMode == .automatic)
        #expect(preferences.widePagePolicy == .fit)
        #expect(preferences.keepsCoverSingle)
    }

    @Test func freshPreferencesFitWidePagesByDefault() {
        #expect(ReaderPreferences().widePagePolicy == .fit)
    }

    @MainActor
    @Test func appStatePersistsReaderPreferencesAcrossRelaunches() throws {
        let suiteName = "ReaderPreferencesTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let container = try AppModelContainer.make(inMemory: true)
        let firstState = AppState(modelContainer: container, credentials: CredentialStore(), defaults: defaults)
        let expected = ReaderPreferences(
            mode: .verticalContinuous,
            spreadMode: .single,
            widePagePolicy: .fit,
            cropPolicy: .automatic,
            pageGap: 19,
            showsStatusBar: true,
            keepsCoverSingle: false,
            brightness: 0.65
        )

        firstState.setReaderPreferences(expected)
        let relaunchedState = AppState(modelContainer: container, credentials: CredentialStore(), defaults: defaults)

        #expect(relaunchedState.readerPreferences() == expected)
    }

    @MainActor
    @Test func appStatePersistsEPUBTypographyPreferencesAcrossRelaunches() throws {
        let suiteName = "EPUBReaderPreferencesTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let container = try AppModelContainer.make(inMemory: true)
        let firstState = AppState(modelContainer: container, credentials: CredentialStore(), defaults: defaults)
        let expected = EPUBReaderPreferences(
            mode: .scrolling,
            theme: .sepia,
            fontFamily: .athelas,
            fontSize: 22,
            lineHeight: 1.75,
            horizontalMargin: 38,
            textAlignment: .justified,
            paragraphStyle: .indented,
            characterSpacing: 0.03,
            wordSpacing: 0.14
        )

        firstState.setEPUBReaderPreferences(expected)
        firstState.refreshReaderSettings()
        let relaunchedState = AppState(modelContainer: container, credentials: CredentialStore(), defaults: defaults)

        #expect(relaunchedState.epubReaderPreferences() == expected)
    }

    @MainActor
    @Test func seriesImageEditsInheritLaterDefaultsAndGlobalEditsRemoveOnlyChangedOverrides() throws {
        let suite = "ScopedImagePreferences.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let container = try AppModelContainer.make(inMemory: true)
        let state = AppState(modelContainer: container, defaults: defaults)
        let series = SeriesKey(serverID: ServerID(), remoteID: "same-id")
        let otherServer = SeriesKey(serverID: ServerID(), remoteID: series.remoteID)
        let original = ReaderPreferences()
        state.setReaderPreferences(original)
        var draft = original
        draft.mode = .verticalContinuous
        draft.pageGap = 20

        #expect(try state.saveReaderPreferences(draft, comparedTo: original, for: series, scope: .series) == draft)
        #expect(state.readerPreferences() == original)
        #expect(state.readerPreferences(for: otherServer, defaults: original) == original)

        var updatedDefaults = original
        updatedDefaults.spreadMode = .double
        state.setReaderPreferences(updatedDefaults)
        let restored = AppState(modelContainer: container, defaults: defaults)
        let baseline = restored.readerPreferences(for: series, defaults: updatedDefaults)
        #expect(baseline.mode == .verticalContinuous)
        #expect(baseline.pageGap == 20)
        #expect(baseline.spreadMode == .double)

        var newDraft = baseline
        newDraft.mode = .pagedLeftToRight
        #expect(try restored.saveReaderPreferences(newDraft, comparedTo: baseline, for: series, scope: .global) == newDraft)
        updatedDefaults.mode = .pagedLeftToRight
        #expect(restored.readerPreferences() == updatedDefaults)
        updatedDefaults.mode = .pagedRightToLeft
        restored.setReaderPreferences(updatedDefaults)
        #expect(restored.readerPreferences(for: series, defaults: updatedDefaults).mode == .pagedRightToLeft)
        #expect(restored.readerPreferences(for: series, defaults: updatedDefaults).pageGap == 20)
    }

    @MainActor
    @Test func epubPreviewPresetAndSeriesSaveKeepGlobalSettingsUntilExplicitlySaved() throws {
        let suite = "ScopedEPUBPreferences.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let container = try AppModelContainer.make(inMemory: true)
        let state = AppState(modelContainer: container, defaults: defaults)
        let series = SeriesKey(serverID: ServerID(), remoteID: "novels")
        let otherSeries = SeriesKey(serverID: series.serverID, remoteID: "other")
        let baseline = state.epubReaderPreferences(for: series)
        var draft = baseline
        draft.fontSize = 23
        draft.characterSpacing = 0.04

        let preset = try #require(state.saveEPUBReaderPreset(named: "Preview", preferences: draft, updatesDefaults: false))
        #expect(preset.preferences == draft)
        #expect(state.epubReaderPreferences() == baseline)
        #expect(try state.saveEPUBReaderPreferences(draft, comparedTo: baseline, for: series, scope: .series) == draft)
        #expect(state.epubReaderPreferences(for: otherSeries) == baseline)

        var replacement = draft
        replacement.fontSize = 25
        #expect(try state.saveEPUBReaderPreferences(replacement, comparedTo: draft, for: series, scope: .global) == replacement)

        let restored = AppState(modelContainer: container, defaults: defaults)
        #expect(restored.epubReaderPresets == [preset])
        #expect(restored.epubReaderPreferences(for: series) == replacement)
        #expect(restored.epubReaderPreferences(for: otherSeries).fontSize == 25)
        #expect(restored.epubReaderPreferences(for: otherSeries).characterSpacing == baseline.characterSpacing)
        #expect(restored.readerPreferences(for: series, defaults: ReaderPreferences()) == ReaderPreferences())
    }

    @Test func epubPresetCapturesEveryOptionAndReplacesDuplicateNames() throws {
        let first = EPUBReaderPreferences(
            mode: .scrolling,
            theme: .sepia,
            fontFamily: .charter,
            fontSize: 23,
            lineHeight: 1.8,
            horizontalMargin: 42,
            textAlignment: .justified,
            paragraphStyle: .indented,
            characterSpacing: 0.04,
            wordSpacing: 0.18
        )
        let replacement = EPUBReaderPreferences(theme: .black, fontFamily: .system, fontSize: 20)
        var settings = EPUBReaderSettings()

        let savedOriginal = settings.savePreset(named: "  Evening  ", preferences: first)
        let original = try #require(savedOriginal)
        let savedUpdate = settings.savePreset(named: "evening", preferences: replacement)
        let updated = try #require(savedUpdate)

        #expect(settings.presets.count == 1)
        #expect(updated.id == original.id)
        #expect(settings.presets[0].name == "evening")
        #expect(settings.presets[0].preferences == replacement)
        #expect(settings.preferences == replacement)
    }

    @MainActor
    @Test func readerDefaultsPresetsAndSeriesEditsSyncOnlyForParticipatingDevices() throws {
        let firstSuiteName = "EPUBPresetFirstDeviceTests.\(UUID().uuidString)"
        let secondSuiteName = "EPUBPresetSecondDeviceTests.\(UUID().uuidString)"
        let firstDefaults = try #require(UserDefaults(suiteName: firstSuiteName))
        let secondDefaults = try #require(UserDefaults(suiteName: secondSuiteName))
        defer {
            firstDefaults.removePersistentDomain(forName: firstSuiteName)
            secondDefaults.removePersistentDomain(forName: secondSuiteName)
        }
        let container = try AppModelContainer.make(inMemory: true)
        let firstDevice = AppState(modelContainer: container, credentials: CredentialStore(), defaults: firstDefaults)
        let imageDefaults = ReaderPreferences(mode: .pagedRightToLeft, pageGap: 14)
        let series = SeriesKey(serverID: ServerID(), remoteID: "series")
        var seriesImageSettings = imageDefaults
        seriesImageSettings.mode = .verticalContinuous
        firstDevice.setReaderPreferences(imageDefaults)
        try firstDevice.saveReaderPreferences(
            seriesImageSettings, comparedTo: imageDefaults, for: series, scope: .series
        )
        let expected = EPUBReaderPreferences(
            mode: .scrolling,
            theme: .black,
            fontFamily: .iowanOldStyle,
            fontSize: 25,
            lineHeight: 1.9,
            horizontalMargin: 50,
            textAlignment: .left,
            paragraphStyle: .margin,
            characterSpacing: 0.02,
            wordSpacing: 0.11
        )
        let saved = try #require(firstDevice.saveEPUBReaderPreset(named: "Night", preferences: expected))
        var seriesEPUBSettings = expected
        seriesEPUBSettings.fontSize = 31
        try firstDevice.saveEPUBReaderPreferences(
            seriesEPUBSettings, comparedTo: expected, for: series, scope: .series
        )
        #expect(try container.mainContext.fetch(FetchDescriptor<PreferenceRecord>()).isEmpty)

        let secondDevice = AppState(modelContainer: container, credentials: CredentialStore(), defaults: secondDefaults)
        secondDevice.setReaderPreferences(ReaderPreferences(mode: .pagedLeftToRight), inferred: true)
        firstDevice.setReaderSettingsSync(true)
        secondDevice.refreshReaderSettings()
        #expect(!secondDevice.syncsReaderSettings)
        #expect(secondDevice.readerPreferences()?.mode == .pagedLeftToRight)
        #expect(secondDevice.epubReaderPresets.isEmpty)

        secondDevice.setReaderSettingsSync(true)
        #expect(secondDevice.readerPreferences() == imageDefaults)
        #expect(secondDevice.readerPreferences(for: series, defaults: imageDefaults) == seriesImageSettings)
        #expect(secondDevice.epubReaderPresets == [saved])
        #expect(secondDevice.epubReaderPreferences() == expected)
        #expect(secondDevice.epubReaderPreferences(for: series) == seriesEPUBSettings)

        try secondDevice.saveEPUBReaderPreferences(
            expected, comparedTo: seriesEPUBSettings, for: series, scope: .series
        )
        secondDevice.deleteEPUBReaderPreset(id: saved.id)
        firstDevice.refreshReaderSettings()
        #expect(firstDevice.epubReaderPresets.isEmpty)
        #expect(firstDevice.epubReaderPreferences(for: series) == expected)

        secondDevice.setReaderSettingsSync(false)
        secondDevice.setReaderPreferences(seriesImageSettings)
        firstDevice.refreshReaderSettings()
        #expect(firstDevice.readerPreferences() == imageDefaults)
        let relaunched = AppState(modelContainer: container, defaults: secondDefaults)
        #expect(!relaunched.syncsReaderSettings)
        #expect(relaunched.readerPreferences() == seriesImageSettings)

        let optedInRelaunch = AppState(modelContainer: container, defaults: firstDefaults)
        #expect(optedInRelaunch.syncsReaderSettings)
        #expect(optedInRelaunch.readerPreferences() == imageDefaults)
    }

    @MainActor
    @Test func delayedICloudPreferencesReplaceAnInferredMangaModeAcrossSeparateStores() throws {
        let phoneSuite = "ReaderSettingsPhone.\(UUID())"
        let tabletSuite = "ReaderSettingsTablet.\(UUID())"
        let phoneDefaults = try #require(UserDefaults(suiteName: phoneSuite))
        let tabletDefaults = try #require(UserDefaults(suiteName: tabletSuite))
        defer {
            phoneDefaults.removePersistentDomain(forName: phoneSuite)
            tabletDefaults.removePersistentDomain(forName: tabletSuite)
        }
        let phoneCloud = TestReaderSettingsCloud()
        let tabletCloud = TestReaderSettingsCloud()
        let phone = AppState(modelContainer: try AppModelContainer.make(inMemory: true),
                             defaults: phoneDefaults, readerSettingsCloud: phoneCloud)
        let tablet = AppState(modelContainer: try AppModelContainer.make(inMemory: true),
                              defaults: tabletDefaults, readerSettingsCloud: tabletCloud)
        let phonePreferences = ReaderPreferences(mode: .verticalContinuous, pageGap: 16)
        let tabletPreferences = ReaderPreferences(mode: .pagedRightToLeft)
        let series = SeriesKey(serverID: ServerID(), remoteID: "series")
        var override = phonePreferences
        override.pageGap = 25
        let epub = EPUBReaderPreferences(theme: .sepia, fontSize: 21)

        phone.setReaderPreferences(phonePreferences)
        _ = try phone.saveReaderPreferences(override, comparedTo: phonePreferences, for: series, scope: .series)
        let preset = try #require(phone.saveEPUBReaderPreset(named: "Evening", preferences: epub))
        #expect(phoneCloud.values.isEmpty)
        phone.setReaderSettingsSync(true)

        tablet.setReaderPreferences(tabletPreferences, inferred: true)
        tablet.setReaderSettingsSync(true)
        #expect(tabletCloud.values.isEmpty)
        #expect(tablet.readerPreferences()?.mode == .pagedRightToLeft)
        tabletCloud.values = phoneCloud.values
        let delivery = Notification(name: NSUbiquitousKeyValueStore.didChangeExternallyNotification)
        tablet.readerSettingsCloudDidChange(delivery)
        #expect(tablet.readerPreferences() == phonePreferences)
        #expect(tablet.readerPreferences(for: series, defaults: phonePreferences) == override)
        #expect(tablet.epubReaderPreferences() == epub)
        #expect(tablet.epubReaderPresets == [preset])

        tablet.setReaderSettingsSync(false)
        tablet.setReaderPreferences(tabletPreferences)
        tablet.readerSettingsCloudDidChange(delivery)
        #expect(tablet.readerPreferences() == tabletPreferences)
        #expect(tabletCloud.values == phoneCloud.values)
    }

    @MainActor
    @Test func thisDevicesSettingsReplaceANewerLegacyGuessEverywhere() throws {
        let phoneSuite = "ReaderSettingsPublishPhone.\(UUID())"
        let tabletSuite = "ReaderSettingsPublishTablet.\(UUID())"
        let phoneDefaults = try #require(UserDefaults(suiteName: phoneSuite))
        let tabletDefaults = try #require(UserDefaults(suiteName: tabletSuite))
        defer {
            phoneDefaults.removePersistentDomain(forName: phoneSuite)
            tabletDefaults.removePersistentDomain(forName: tabletSuite)
        }
        let cloud = TestReaderSettingsCloud()
        let phone = AppState(modelContainer: try AppModelContainer.make(inMemory: true),
                             defaults: phoneDefaults, readerSettingsCloud: cloud)
        let tablet = AppState(modelContainer: try AppModelContainer.make(inMemory: true),
                              defaults: tabletDefaults, readerSettingsCloud: cloud)
        let vertical = ReaderPreferences(mode: .verticalContinuous)
        let delivery = Notification(name: NSUbiquitousKeyValueStore.didChangeExternallyNotification)

        // The phone's deliberate choice is older than the tablet's mode,
        // which builds 162 and earlier saved with a real date when guessing.
        phone.setReaderPreferences(vertical)
        Thread.sleep(forTimeInterval: 0.01)
        tablet.setReaderPreferences(ReaderPreferences(mode: .pagedRightToLeft))
        phone.setReaderSettingsSync(true)
        tablet.setReaderSettingsSync(true)
        phone.readerSettingsCloudDidChange(delivery)
        #expect(phone.readerPreferences()?.mode == .pagedRightToLeft)
        #expect(phone.readerSettingsSyncStatus().keyValueStore?.mode == .pagedRightToLeft)

        // Restore the phone's choice, then make it the newest everywhere.
        phone.setReaderPreferences(vertical)
        phone.publishReaderSettingsFromThisDevice()
        #expect(phone.readerSettingsLastSentAt != nil)
        let revision = tablet.readerSettingsRevision
        tablet.readerSettingsCloudDidChange(delivery)
        #expect(tablet.readerPreferences() == vertical)
        #expect(tablet.readerSettingsRevision == revision + 1)
        #expect(tablet.readerSettingsLastReceivedAt != nil)
        let status = tablet.readerSettingsSyncStatus()
        #expect(status.thisDevice?.mode == .verticalContinuous)
        #expect(status.keyValueStore?.mode == .verticalContinuous)
        #expect(status.thisDevice?.savedAt != nil)
    }

    @MainActor
    @Test func legacyReaderSettingsStayOnTheDeviceUntilOptIn() throws {
        let suiteName = "EPUBPreferencesMigrationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let expected = EPUBReaderPreferences(mode: .scrolling, theme: .light, fontFamily: .baskerville)
        defaults.set(try JSONEncoder().encode(expected), forKey: "epubReaderPreferences.global.data")
        defaults.set(UUID().uuidString, forKey: "tsundoku.installationDeviceID")

        let container = try AppModelContainer.make(inMemory: true)
        let series = SeriesKey(serverID: ServerID(), remoteID: "legacy")
        let original = ReaderPreferences()
        var draft = original
        draft.pageGap = 30
        var imageDefaults = original
        var overrides = ReaderPreferenceOverrides(defaults: original)
        overrides.save(draft, comparedTo: original, scope: .series, defaults: &imageDefaults)
        let recordID = ReaderPreferences.seriesRecordPrefix + series.id
        container.mainContext.insert(PreferenceRecord(id: recordID, encodedValue: try JSONEncoder().encode(overrides)))
        try container.mainContext.save()

        let state = AppState(modelContainer: container, credentials: CredentialStore(), defaults: defaults)

        #expect(state.epubReaderPreferences() == expected)
        #expect(state.epubReaderPresets.isEmpty)
        #expect(state.readerPreferences(for: series, defaults: original) == draft)
        #expect(try container.mainContext.fetch(FetchDescriptor<PreferenceRecord>()).map(\.id) == [recordID])
        state.setReaderSettingsSync(true)
        let records = try container.mainContext.fetch(FetchDescriptor<PreferenceRecord>())
        #expect(records.contains { $0.id == "readerSettings.shared.v1:epubReaderSettings.global.v1" })
        #expect(records.contains { $0.id == "readerSettings.shared.v1:" + recordID })
    }

    @MainActor
    @Test func openReaderIsSessionOnlyAndItsProgressSurvivesRelaunch() throws {
        let suiteName = "ReaderPresentationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let container = try AppModelContainer.make(inMemory: true)
        let book = readerBook(serverID: ServerID(), title: "Volume 1")
        let firstState = AppState(modelContainer: container, credentials: CredentialStore(), defaults: defaults)

        firstState.presentReader(
            book: book,
            seriesTitle: "Series",
            seriesReadingDirection: "RIGHT_TO_LEFT",
            seriesTags: ["Manga"]
        )

        #expect(firstState.presentedReader?.book == book)
        #expect(defaults.object(forKey: "readerPresentation.active.v1") == nil)
        let checkpoint = ReadingCheckpoint(book: book, zeroBasedPage: 8)
        firstState.progress.recordOffline(checkpoint)

        let relaunchedState = AppState(modelContainer: container, credentials: CredentialStore(), defaults: defaults)
        #expect(relaunchedState.presentedReader == nil)
        #expect(relaunchedState.progress.pendingCheckpoint(for: book.key) == checkpoint)
    }

    @MainActor
    @Test func upgradeDiscardsAnOpenReaderFromAnOlderBuild() throws {
        let suiteName = "LegacyReaderPresentationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let container = try AppModelContainer.make(inMemory: true)
        let book = readerBook(serverID: ServerID(), title: "Volume 1")
        let legacy = LegacyReaderPresentation(book: book)
        defaults.set(try JSONEncoder().encode(legacy), forKey: "readerPresentation.active.v1")

        let relaunchedState = AppState(modelContainer: container, credentials: CredentialStore(), defaults: defaults)
        #expect(relaunchedState.presentedReader == nil)
        #expect(defaults.object(forKey: "readerPresentation.active.v1") == nil)
    }

    private struct LegacyReaderPresentation: Encodable {
        var id = UUID()
        let book: Book
        var seriesTitle = "Series"
        var seriesReadingDirection = "RIGHT_TO_LEFT"
        var seriesTags: [String] = []
        var opensDownloadedPackage = false
    }

    private func readerBook(serverID: ServerID, remoteID: String = "book", title: String) -> Book {
        return Book(
            key: BookKey(serverID: serverID, remoteID: remoteID),
            seriesKey: SeriesKey(serverID: serverID, remoteID: "series"),
            title: title,
            number: remoteID,
            numberSort: Double(remoteID) ?? 1,
            sizeBytes: 1_024,
            fileHash: "revision-\(remoteID)",
            mediaType: "application/zip",
            pageCount: 20,
            readPage: 5,
            completed: false,
            readProgressModifiedAt: .now,
            lastModified: .now
        )
    }
}

private actor InMemoryAppAppearanceMirror: AppAppearanceMirrorStoring {
    private(set) var snapshot: AppAppearanceSnapshot?

    func reconcileAppAppearance(_ local: AppAppearanceSnapshot?) -> AppAppearanceSnapshot? {
        if let local, local.isNewer(than: snapshot) { snapshot = local }
        return snapshot
    }
}

@MainActor
private final class TestReaderSettingsCloud: ReaderSettingsCloudStoring {
    var values: [String: Data] = [:]

    func data(forKey key: String) -> Data? { values[key] }
    func set(_ value: Any?, forKey key: String) { values[key] = value as? Data }
    func synchronize() -> Bool { true }
}
