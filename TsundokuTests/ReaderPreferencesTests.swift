import Foundation
import SwiftData
import Testing
@testable import Tsundoku

struct ReaderPreferencesTests {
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
        firstState.flushEPUBReaderSettingsMirror()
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
    @Test func epubPresetsSyncThroughTheCloudBackedPreferenceStore() throws {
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

        let secondDevice = AppState(modelContainer: container, credentials: CredentialStore(), defaults: secondDefaults)

        #expect(secondDevice.epubReaderPresets == [saved])
        #expect(secondDevice.epubReaderPreferences() == expected)

        secondDevice.deleteEPUBReaderPreset(id: saved.id)
        firstDevice.refreshEPUBReaderSettings()
        #expect(firstDevice.epubReaderPresets.isEmpty)
    }

    @MainActor
    @Test func olderEPUBPreferencesMigrateIntoTheSyncedSettingsLibrary() throws {
        let suiteName = "EPUBPreferencesMigrationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let expected = EPUBReaderPreferences(mode: .scrolling, theme: .light, fontFamily: .baskerville)
        defaults.set(try JSONEncoder().encode(expected), forKey: "epubReaderPreferences.global.data")

        let container = try AppModelContainer.make(inMemory: true)
        let state = AppState(modelContainer: container, credentials: CredentialStore(), defaults: defaults)

        #expect(state.epubReaderPreferences() == expected)
        #expect(state.epubReaderPresets.isEmpty)
        let records = try container.mainContext.fetch(FetchDescriptor<PreferenceRecord>())
        #expect(records.contains { $0.id == "epubReaderSettings.global.v1" })
    }

    @MainActor
    @Test func appStateRestoresAnOpenReaderAcrossRelaunchesUntilItIsClosed() throws {
        let suiteName = "ReaderPresentationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let container = try AppModelContainer.make(inMemory: true)
        let book = readerBook(serverID: ServerID(), title: "Volume 1")
        let firstState = AppState(modelContainer: container, credentials: CredentialStore(), defaults: defaults)

        firstState.presentReader(
            book: book,
            seriesTitle: "Persistent series",
            seriesReadingDirection: "RIGHT_TO_LEFT",
            seriesTags: ["Manga"]
        )

        let relaunchedState = AppState(modelContainer: container, credentials: CredentialStore(), defaults: defaults)
        let restored = try #require(relaunchedState.presentedReader)
        #expect(restored.book == book)
        #expect(restored.seriesTitle == "Persistent series")
        #expect(restored.seriesReadingDirection == "RIGHT_TO_LEFT")
        #expect(restored.seriesTags == ["Manga"])

        relaunchedState.dismissReader()
        let stateAfterClosing = AppState(modelContainer: container, credentials: CredentialStore(), defaults: defaults)
        #expect(stateAfterClosing.presentedReader == nil)
    }

    @MainActor
    @Test func adjacentBookChangesUpdateTheRestorableReaderSession() throws {
        let suiteName = "ReaderBookTransitionPersistenceTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let container = try AppModelContainer.make(inMemory: true)
        let state = AppState(modelContainer: container, credentials: CredentialStore(), defaults: defaults)
        let serverID = ServerID()
        let firstBook = readerBook(serverID: serverID, remoteID: "1", title: "Volume 1")
        let secondBook = readerBook(serverID: serverID, remoteID: "2", title: "Volume 2")

        state.presentReader(
            book: firstBook,
            seriesTitle: "Persistent series",
            seriesReadingDirection: "RIGHT_TO_LEFT",
            seriesTags: []
        )
        let presentationID = try #require(state.presentedReader?.id)
        state.updatePresentedReaderBook(secondBook, presentationID: presentationID)

        let relaunchedState = AppState(modelContainer: container, credentials: CredentialStore(), defaults: defaults)
        #expect(relaunchedState.presentedReader?.book == secondBook)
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
