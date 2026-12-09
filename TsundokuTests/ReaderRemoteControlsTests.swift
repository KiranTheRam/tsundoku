import Foundation
import Testing
import UIKit
@testable import Tsundoku

struct ReaderRemoteControlsTests {
    private let space = ReaderRemoteKey.event(usage: 0x2C)
    private let pageDown = ReaderRemoteKey.event(usage: 0x4E)
    private let buttonA = ReaderRemoteEvent(input: .gamepad(element: "Button A"), label: "A", systemImage: "a.circle")

    private func binding(_ event: ReaderRemoteEvent, _ action: ReaderRemoteAction) -> ReaderRemoteBinding {
        ReaderRemoteBinding(input: event.input, action: action, label: event.label, systemImage: event.systemImage)
    }

    @Test func bindingsStartEmptyWithNoPresets() {
        let bindings = ReaderRemoteBindings()
        #expect(bindings.isEmpty)
        for action in ReaderRemoteAction.allCases {
            #expect(bindings.bindings(for: action).isEmpty)
        }
        #expect(!bindings.hasKeyBindings)
    }

    @Test func anInputDoesOneActionAndAnActionCanHaveSeveralInputs() {
        var bindings = ReaderRemoteBindings()
        bindings.bind(binding(space, .nextPage))
        bindings.bind(binding(buttonA, .nextPage))
        bindings.bind(binding(ReaderPencilGesture.doubleTap.event, .previousPage))

        #expect(bindings.action(for: space.input) == .nextPage)
        #expect(bindings.action(for: buttonA.input) == .nextPage)
        #expect(bindings.action(for: .pencil(.doubleTap)) == .previousPage)
        #expect(bindings.action(for: .pencil(.squeeze)) == nil)
        #expect(bindings.bindings(for: .nextPage).map(\.input) == [space.input, buttonA.input])

        // Binding a bound input again moves it rather than duplicating it.
        bindings.bind(binding(space, .toggleControls))
        #expect(bindings.action(for: space.input) == .toggleControls)
        #expect(bindings.bindings.count == 3)
        #expect(bindings.bindings(for: .nextPage).map(\.input) == [buttonA.input])
    }

    @Test func removingBindings() {
        var bindings = ReaderRemoteBindings()
        bindings.bind(binding(space, .nextPage))
        bindings.bind(binding(pageDown, .nextPage))
        bindings.remove(space.input)
        #expect(bindings.action(for: space.input) == nil)
        #expect(bindings.boundKeyUsages == [0x4E])
        bindings.removeAll()
        #expect(bindings.isEmpty)
    }

    @Test func onlyKeyboardBindingsCountAsBoundKeys() {
        var bindings = ReaderRemoteBindings()
        bindings.bind(binding(buttonA, .nextPage))
        bindings.bind(binding(ReaderPencilGesture.squeeze.event, .toggleControls))
        #expect(!bindings.hasKeyBindings)
        bindings.bind(binding(pageDown, .previousPage))
        #expect(bindings.boundKeyUsages == [0x4E])
    }

    @Test func bindingsRoundTripAndBadDataMeansNoBindings() throws {
        var bindings = ReaderRemoteBindings()
        bindings.bind(binding(space, .nextPage))
        bindings.bind(binding(buttonA, .previousPage))
        bindings.bind(binding(ReaderPencilGesture.doubleTap.event, .toggleControls))
        let data = try #require(bindings.encoded())
        #expect(ReaderRemoteBindings.decode(data) == bindings)

        #expect(ReaderRemoteBindings.decode(nil).isEmpty)
        #expect(ReaderRemoteBindings.decode(Data("not json".utf8)).isEmpty)
    }

    @MainActor
    @Test func bindingsPersistAcrossLaunches() throws {
        let suiteName = "ReaderRemoteControlsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let first = ReaderRemoteControls(defaults: defaults)
        #expect(first.bindings.isEmpty)
        first.bind(pageDown, to: .nextPage)
        first.bind(buttonA, to: .previousPage)

        let relaunched = ReaderRemoteControls(defaults: defaults)
        #expect(relaunched.bindings == first.bindings)
        relaunched.remove(pageDown.input)
        #expect(ReaderRemoteControls(defaults: defaults).bindings.action(for: pageDown.input) == nil)

        // Reset This Device clears UserDefaults behind the running object.
        defaults.removeObject(forKey: ReaderRemoteBindings.storageKey)
        relaunched.reloadBindings()
        #expect(relaunched.bindings.isEmpty)
    }

    @MainActor
    @Test func pressesReachTheNewestActiveReaderOnlyWhenBound() throws {
        let suiteName = "ReaderRemoteControlsRouting.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let controls = ReaderRemoteControls(defaults: defaults)
        controls.bind(space, to: .nextPage)

        var older: [ReaderRemoteAction] = []
        var newer: [ReaderRemoteAction] = []
        let olderID = UUID()
        let newerID = UUID()
        controls.setReceiver(olderID) { older.append($0) }
        controls.setReceiver(newerID) { newer.append($0) }

        controls.receive(space)
        controls.receive(pageDown)
        #expect(newer == [.nextPage])
        #expect(older.isEmpty)

        // An inactive reader (settings open, closed) stops receiving.
        controls.setReceiver(newerID, perform: nil)
        controls.receive(space)
        #expect(older == [.nextPage])
        #expect(newer == [.nextPage])

        controls.setReceiver(olderID, perform: nil)
        controls.receive(space)
        #expect(older == [.nextPage])
    }

    @MainActor
    @Test func captureTakesEveryPressInsteadOfTheReader() throws {
        let suiteName = "ReaderRemoteControlsCapture.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let controls = ReaderRemoteControls(defaults: defaults)
        controls.bind(space, to: .nextPage)

        var actions: [ReaderRemoteAction] = []
        var captured: [ReaderRemoteEvent] = []
        controls.setReceiver(UUID()) { actions.append($0) }
        controls.beginCapture { captured.append($0) }
        controls.receive(space)
        controls.receive(pageDown)
        #expect(captured == [space, pageDown])
        #expect(actions.isEmpty)

        controls.endCapture()
        controls.receive(space)
        #expect(actions == [.nextPage])
    }

    @Test func captureOutcomes() {
        var bindings = ReaderRemoteBindings()
        bindings.bind(binding(space, .previousPage))
        #expect(ReaderRemoteCapture.outcome(for: pageDown.input, action: .nextPage, bindings: bindings) == .bind)
        #expect(ReaderRemoteCapture.outcome(for: space.input, action: .previousPage, bindings: bindings) == .alreadyBound)
        #expect(ReaderRemoteCapture.outcome(for: space.input, action: .nextPage, bindings: bindings)
            == .boundElsewhere(.previousPage))
    }

    @Test func keyNamesCoverPageTurnersAndKeyboards() {
        #expect(ReaderRemoteKey.label(usage: 0x04) == "A")
        #expect(ReaderRemoteKey.label(usage: 0x1D) == "Z")
        #expect(ReaderRemoteKey.label(usage: 0x1E) == "1")
        #expect(ReaderRemoteKey.label(usage: 0x27) == "0")
        #expect(ReaderRemoteKey.label(usage: 0x2C) == "Space")
        #expect(ReaderRemoteKey.label(usage: 0x3A) == "F1")
        #expect(ReaderRemoteKey.label(usage: 0x45) == "F12")
        #expect(ReaderRemoteKey.label(usage: 0x68) == "F13")
        #expect(ReaderRemoteKey.label(usage: 0x4B) == "Page Up")
        #expect(ReaderRemoteKey.label(usage: 0x4E) == "Page Down")
        #expect(ReaderRemoteKey.label(usage: 0x4F) == "Right Arrow")
        #expect(ReaderRemoteKey.label(usage: 0x50) == "Left Arrow")
        #expect(ReaderRemoteKey.label(usage: 0x59) == "Keypad 1")
        #expect(ReaderRemoteKey.label(usage: 0x62) == "Keypad 0")
        #expect(ReaderRemoteKey.label(usage: 0xB5) == "Key 0xB5")
    }

    @Test func modifierKeysNeverBindAndCommandShortcutsPassThrough() {
        for usage in 0xE0...0xE7 {
            #expect(!ReaderRemoteKey.isBindable(usage: usage))
        }
        #expect(!ReaderRemoteKey.isBindable(usage: 0x00))
        #expect(ReaderRemoteKey.shouldHandle(usage: 0x2C, commandHeld: false))
        #expect(!ReaderRemoteKey.shouldHandle(usage: 0x2C, commandHeld: true))
    }

    @Test func applePencilGesturesSetToIgnoreDoNothing() {
        #expect(!ReaderPencilPreference.allows(.ignore))
        #expect(ReaderPencilPreference.allows(.switchEraser))
        #expect(ReaderPencilPreference.allows(.switchPrevious))
    }

    @MainActor
    @Test func builtInReaderKeysStepAsideForBoundKeys() {
        #expect(ReaderBuiltInKeys.commands(excluding: []).count == 3)
        let remaining = ReaderBuiltInKeys.commands(excluding: [0x4F, 0x2C])
        #expect(remaining.map(\.usage) == [0x50])
        #expect(remaining.first?.next == false)
    }
}
