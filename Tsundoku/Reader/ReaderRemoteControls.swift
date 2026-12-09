import Foundation
import GameController
import SwiftUI
import UIKit

/// What a bound button does in a reader. "Next" and "previous" follow the
/// reading order, so in right-to-left manga Next Page moves to the left.
enum ReaderRemoteAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case nextPage
    case previousPage
    case toggleControls

    var id: String { rawValue }

    var title: String {
        switch self {
        case .nextPage: "Next Page"
        case .previousPage: "Previous Page"
        case .toggleControls: "Show or Hide Controls"
        }
    }

    var systemImage: String {
        switch self {
        case .nextPage: "arrow.forward"
        case .previousPage: "arrow.backward"
        case .toggleControls: "rectangle.on.rectangle"
        }
    }
}

enum ReaderPencilGesture: String, Codable, CaseIterable, Sendable {
    case doubleTap
    case squeeze

    var title: String {
        switch self {
        case .doubleTap: "Apple Pencil Double-Tap"
        case .squeeze: "Apple Pencil Squeeze"
        }
    }
}

/// A physical input the user can bind. Keys are identified by their USB HID
/// usage, so a page-turner pedal that sends an unusual key still binds.
enum ReaderRemoteInput: Hashable, Codable, Sendable {
    case key(usage: Int)
    case gamepad(element: String)
    case pencil(ReaderPencilGesture)
}

struct ReaderRemoteBinding: Hashable, Codable, Identifiable, Sendable {
    var input: ReaderRemoteInput
    var action: ReaderRemoteAction
    /// The name shown in Settings, captured when the input was bound, since
    /// the controller that produced it may not be connected later.
    var label: String
    var systemImage: String

    var id: ReaderRemoteInput { input }
}

/// The user's bindings. There are no built-in presets: the list starts empty
/// and holds only what the user binds. Each input does one action; an action
/// can have several inputs.
struct ReaderRemoteBindings: Codable, Equatable, Sendable {
    static let storageKey = "readerRemoteBindings.v1"

    private(set) var bindings: [ReaderRemoteBinding] = []

    var isEmpty: Bool { bindings.isEmpty }

    func action(for input: ReaderRemoteInput) -> ReaderRemoteAction? {
        bindings.first { $0.input == input }?.action
    }

    func binding(for input: ReaderRemoteInput) -> ReaderRemoteBinding? {
        bindings.first { $0.input == input }
    }

    func bindings(for action: ReaderRemoteAction) -> [ReaderRemoteBinding] {
        bindings.filter { $0.action == action }
    }

    /// Keyboard keys that do something in the reader, so the reader's own
    /// key commands can step aside for them.
    var boundKeyUsages: Set<Int> {
        Set(bindings.compactMap { binding in
            if case .key(let usage) = binding.input { usage } else { nil }
        })
    }

    var hasKeyBindings: Bool { !boundKeyUsages.isEmpty }

    /// Binds the input, replacing whatever it did before.
    mutating func bind(_ binding: ReaderRemoteBinding) {
        if let index = bindings.firstIndex(where: { $0.input == binding.input }) {
            bindings[index] = binding
        } else {
            bindings.append(binding)
        }
    }

    mutating func remove(_ input: ReaderRemoteInput) {
        bindings.removeAll { $0.input == input }
    }

    mutating func removeAll() {
        bindings.removeAll()
    }

    /// Unreadable or missing data means no bindings, never a crash.
    static func decode(_ data: Data?) -> ReaderRemoteBindings {
        guard let data,
              let decoded = try? JSONDecoder().decode(ReaderRemoteBindings.self, from: data) else {
            return ReaderRemoteBindings()
        }
        return decoded
    }

    func encoded() -> Data? {
        try? JSONEncoder().encode(self)
    }
}

/// One press from any device, as it reaches the router.
struct ReaderRemoteEvent: Equatable, Sendable {
    let input: ReaderRemoteInput
    let label: String
    let systemImage: String
}

/// Names and filters for keyboard keys, by USB HID usage.
enum ReaderRemoteKey {
    /// Shift, Control, Option and Command, left and right. They are held with
    /// other keys rather than pressed alone, so they never bind.
    static let modifierUsages: ClosedRange<Int> = 0xE0...0xE7

    static func isBindable(usage: Int) -> Bool {
        usage > 0x03 && !modifierUsages.contains(usage)
    }

    /// While Command is held, keys belong to app and system shortcuts.
    static func shouldHandle(usage: Int, commandHeld: Bool) -> Bool {
        isBindable(usage: usage) && !commandHeld
    }

    static func label(usage: Int) -> String {
        switch usage {
        case 0x04...0x1D:
            return String(Character(Unicode.Scalar(UInt8(ascii: "A") + UInt8(usage - 0x04))))
        case 0x1E...0x26:
            return String(usage - 0x1D)
        case 0x27: return "0"
        case 0x28: return "Return"
        case 0x29: return "Escape"
        case 0x2A: return "Delete"
        case 0x2B: return "Tab"
        case 0x2C: return "Space"
        case 0x2D: return "-"
        case 0x2E: return "="
        case 0x2F: return "["
        case 0x30: return "]"
        case 0x31: return "\\"
        case 0x33: return ";"
        case 0x34: return "'"
        case 0x35: return "`"
        case 0x36: return ","
        case 0x37: return "."
        case 0x38: return "/"
        case 0x39: return "Caps Lock"
        case 0x3A...0x45: return "F\(usage - 0x39)"
        case 0x49: return "Insert"
        case 0x4A: return "Home"
        case 0x4B: return "Page Up"
        case 0x4C: return "Forward Delete"
        case 0x4D: return "End"
        case 0x4E: return "Page Down"
        case 0x4F: return "Right Arrow"
        case 0x50: return "Left Arrow"
        case 0x51: return "Down Arrow"
        case 0x52: return "Up Arrow"
        case 0x58: return "Keypad Enter"
        case 0x59...0x61: return "Keypad \(usage - 0x58)"
        case 0x62: return "Keypad 0"
        case 0x68...0x73: return "F\(usage - 0x5B)"
        case 0x7F: return "Mute"
        case 0x80: return "Volume Up"
        case 0x81: return "Volume Down"
        default: return String(format: "Key 0x%02X", usage)
        }
    }

    static func systemImage(usage: Int) -> String {
        switch usage {
        case 0x4F: "arrow.right.square"
        case 0x50: "arrow.left.square"
        case 0x51: "arrow.down.square"
        case 0x52: "arrow.up.square"
        case 0x2C: "space"
        case 0x28, 0x58: "return"
        case 0x4B, 0x4E: "doc.text"
        default: "keyboard"
        }
    }

    static func event(usage: Int) -> ReaderRemoteEvent {
        ReaderRemoteEvent(input: .key(usage: usage), label: label(usage: usage),
                          systemImage: systemImage(usage: usage))
    }
}

/// Listens to keyboards (including Bluetooth page turners, which present
/// themselves as keyboards), game controllers and Apple Pencil, and sends
/// each bound press to the reader on screen. Bindings stay on this device:
/// a pedal or controller belongs to the device it is paired with.
@MainActor @Observable final class ReaderRemoteControls {
    static let shared = ReaderRemoteControls()

    private(set) var bindings: ReaderRemoteBindings
    private(set) var hasKeyboard = false
    private(set) var controllerNames: [String] = []

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var receivers: [(id: UUID, perform: (ReaderRemoteAction) -> Void)] = []
    @ObservationIgnored private var capture: ((ReaderRemoteEvent) -> Void)?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var isMonitoring = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        bindings = ReaderRemoteBindings.decode(defaults.data(forKey: ReaderRemoteBindings.storageKey))
    }

    // MARK: Bindings

    func bind(_ event: ReaderRemoteEvent, to action: ReaderRemoteAction) {
        bindings.bind(ReaderRemoteBinding(input: event.input, action: action,
                                          label: event.label, systemImage: event.systemImage))
        save()
    }

    func remove(_ input: ReaderRemoteInput) {
        bindings.remove(input)
        save()
    }

    func removeAll() {
        bindings.removeAll()
        save()
    }

    private func save() {
        defaults.set(bindings.encoded(), forKey: ReaderRemoteBindings.storageKey)
    }

    /// Picks up changes made outside this object, such as Reset This Device
    /// clearing UserDefaults. Readers and Settings call it when they appear.
    func reloadBindings() {
        let stored = ReaderRemoteBindings.decode(defaults.data(forKey: ReaderRemoteBindings.storageKey))
        if stored != bindings { bindings = stored }
    }

    // MARK: Routing

    /// The newest active reader receives actions. Readers register when they
    /// can turn pages and unregister when they cannot (settings, sheets).
    func setReceiver(_ id: UUID, perform: ((ReaderRemoteAction) -> Void)?) {
        receivers.removeAll { $0.id == id }
        if let perform {
            receivers.append((id, perform))
            reloadBindings()
            startMonitoring()
        }
    }

    /// While Settings is waiting for a press, every press goes there instead
    /// of to a reader, whether it is bound or not.
    func beginCapture(_ handler: @escaping (ReaderRemoteEvent) -> Void) {
        capture = handler
        startMonitoring()
    }

    func endCapture() {
        capture = nil
    }

    func receive(_ event: ReaderRemoteEvent) {
        if let capture {
            capture(event)
            return
        }
        guard let action = bindings.action(for: event.input),
              let receiver = receivers.last else { return }
        receiver.perform(action)
    }

    // MARK: Devices

    func startMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true
        let center = NotificationCenter.default
        let deviceNames: [Notification.Name] = [
            .GCKeyboardDidConnect, .GCKeyboardDidDisconnect,
            .GCControllerDidConnect, .GCControllerDidDisconnect
        ]
        for name in deviceNames {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.configureDevices() }
            })
        }
        configureDevices()
    }

    private func configureDevices() {
        configureKeyboard(GCKeyboard.coalesced)
        let controllers = GCController.controllers()
        for controller in controllers { configureController(controller) }
        controllerNames = controllers.map { $0.vendorName ?? "Game Controller" }
    }

    private func configureKeyboard(_ keyboard: GCKeyboard?) {
        hasKeyboard = keyboard != nil
        guard let keyboard, let input = keyboard.keyboardInput else { return }
        keyboard.handlerQueue = .main
        input.keyChangedHandler = { [weak self] input, _, keyCode, pressed in
            guard pressed, let self else { return }
            let usage = Int(keyCode.rawValue)
            let commandHeld = input.button(forKeyCode: .leftGUI)?.isPressed == true
                || input.button(forKeyCode: .rightGUI)?.isPressed == true
            guard ReaderRemoteKey.shouldHandle(usage: usage, commandHeld: commandHeld) else { return }
            MainActor.assumeIsolated { self.receive(ReaderRemoteKey.event(usage: usage)) }
        }
    }

    private func configureController(_ controller: GCController) {
        controller.handlerQueue = .main
        let profile = controller.physicalInputProfile
        var directionButtons = Set<ObjectIdentifier>()
        let directions: [(String, KeyPath<GCControllerDirectionPad, GCControllerButtonInput>)] = [
            ("Up", \.up), ("Down", \.down), ("Left", \.left), ("Right", \.right)
        ]
        for (padName, pad) in profile.dpads {
            let padLabel = pad.localizedName ?? padName
            for (direction, keyPath) in directions {
                let button = pad[keyPath: keyPath]
                directionButtons.insert(ObjectIdentifier(button))
                let event = ReaderRemoteEvent(
                    input: .gamepad(element: "\(padName) \(direction)"),
                    label: "\(padLabel) \(direction)",
                    systemImage: pad.sfSymbolsName ?? "dpad"
                )
                observe(button, event: event)
            }
        }
        for (name, button) in profile.buttons where name != GCInputButtonHome {
            guard !directionButtons.contains(ObjectIdentifier(button)) else { continue }
            let event = ReaderRemoteEvent(
                input: .gamepad(element: name),
                label: button.localizedName ?? name,
                systemImage: button.sfSymbolsName ?? "gamecontroller"
            )
            observe(button, event: event)
        }
    }

    private func observe(_ button: GCControllerButtonInput, event: ReaderRemoteEvent) {
        button.pressedChangedHandler = { [weak self] _, _, pressed in
            guard pressed, let self else { return }
            MainActor.assumeIsolated { self.receive(event) }
        }
    }
}

// MARK: - Apple Pencil

/// An invisible view that hears Apple Pencil double-taps and squeezes. It
/// sits behind the reader's content, so it never takes the content's touches.
struct ReaderPencilInteractionView: UIViewRepresentable {
    let onGesture: (ReaderPencilGesture) -> Void

    func makeUIView(context: Context) -> PencilView {
        let view = PencilView()
        view.onGesture = onGesture
        return view
    }

    func updateUIView(_ view: PencilView, context: Context) {
        view.onGesture = onGesture
    }

    final class PencilView: UIView, UIPencilInteractionDelegate {
        var onGesture: ((ReaderPencilGesture) -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            addInteraction(UIPencilInteraction(delegate: self))
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        func pencilInteraction(_ interaction: UIPencilInteraction,
                               didReceiveTap tap: UIPencilInteraction.Tap) {
            guard ReaderPencilPreference.allows(UIPencilInteraction.preferredTapAction) else { return }
            onGesture?(.doubleTap)
        }

        func pencilInteraction(_ interaction: UIPencilInteraction,
                               didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
            guard squeeze.phase == .ended,
                  ReaderPencilPreference.allows(UIPencilInteraction.preferredSqueezeAction) else { return }
            onGesture?(.squeeze)
        }
    }
}

/// Apple Pencil gestures the user set to Ignore in Settings > Apple Pencil
/// do nothing in Tsundoku either, as Apple's guidelines ask.
enum ReaderPencilPreference {
    static func allows(_ action: UIPencilPreferredAction) -> Bool {
        action != .ignore
    }
}

extension ReaderPencilGesture {
    var event: ReaderRemoteEvent {
        ReaderRemoteEvent(input: .pencil(self), label: title, systemImage: "applepencil")
    }
}

// MARK: - Reader hookup

private struct ReaderRemoteControlsModifier: ViewModifier {
    let isActive: Bool
    let perform: (ReaderRemoteAction) -> Void
    @State private var receiverID = UUID()

    func body(content: Content) -> some View {
        content
            .background {
                ReaderPencilInteractionView { gesture in
                    ReaderRemoteControls.shared.receive(gesture.event)
                }
                .ignoresSafeArea()
            }
            .onAppear { register(isActive) }
            .onChange(of: isActive) { (_: Bool, active: Bool) in register(active) }
            .onDisappear { ReaderRemoteControls.shared.setReceiver(receiverID, perform: nil) }
    }

    private func register(_ active: Bool) {
        ReaderRemoteControls.shared.setReceiver(receiverID, perform: active ? perform : nil)
    }
}

extension View {
    /// Sends the user's bound keyboard, controller and Apple Pencil presses
    /// to this reader while `isActive`.
    func readerRemoteControls(isActive: Bool,
                              perform: @escaping (ReaderRemoteAction) -> Void) -> some View {
        modifier(ReaderRemoteControlsModifier(isActive: isActive, perform: perform))
    }
}
