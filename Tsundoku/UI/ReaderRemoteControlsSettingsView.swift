import SwiftUI

/// Settings > Page Turn Controls: the user binds keyboard keys (including
/// Bluetooth page turners), game controller buttons and Apple Pencil
/// gestures to reader actions. Nothing is bound until the user binds it.
struct ReaderRemoteControlsSettingsView: View {
    @State private var controls = ReaderRemoteControls.shared
    @State private var capturingAction: ReaderRemoteAction?
    @State private var confirmsRemoveAll = false

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    var body: some View {
        Form {
            devicesSection
            ForEach(ReaderRemoteAction.allCases) { action in
                actionSection(action)
            }
            if !controls.bindings.isEmpty {
                Section {
                    Button("Remove All Bindings", systemImage: "trash", role: .destructive) {
                        confirmsRemoveAll = true
                    }
                    .accessibilityIdentifier("pageTurn.removeAll")
                }
                .themedListRow()
            }
        }
        .themedScrollContent()
        .navigationTitle("Page Turn Controls")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            controls.reloadBindings()
            controls.startMonitoring()
        }
        .sheet(item: $capturingAction) { action in
            ReaderRemoteCaptureSheet(action: action, controls: controls)
        }
        .confirmationDialog("Remove all bindings?", isPresented: $confirmsRemoveAll, titleVisibility: .visible) {
            Button("Remove All", role: .destructive) { controls.removeAll() }
        } message: {
            Text("Keys, controller buttons and Apple Pencil gestures will no longer turn pages.")
        }
    }

    private var devicesSection: some View {
        Section {
            LabeledContent("Keyboard") {
                Text(controls.hasKeyboard ? "Connected" : "Not connected")
                    .foregroundStyle(controls.hasKeyboard ? Color.green : Color.secondary)
            }
            LabeledContent("Game controller") {
                Text(controls.controllerNames.isEmpty ? "Not connected" : controls.controllerNames.joined(separator: ", "))
                    .foregroundStyle(controls.controllerNames.isEmpty ? Color.secondary : Color.green)
                    .multilineTextAlignment(.trailing)
            }
        } header: {
            HStack(spacing: 0) {
                Text("Devices")
                ReaderSettingInfo(title: "devices", message: devicesHelp)
            }
        }
        .themedListRow()
    }

    private var devicesHelp: String {
        var text = "Bluetooth page turners and pedals usually connect as keyboards. Bindings are saved on this device only."
        if isPad {
            text += " Apple Pencil double-tap and squeeze can also turn pages, unless they are set to Ignore in Settings > Apple Pencil."
        }
        return text
    }

    private func actionSection(_ action: ReaderRemoteAction) -> some View {
        Section {
            ForEach(controls.bindings.bindings(for: action)) { binding in
                Label(binding.label, systemImage: binding.systemImage)
                    .accessibilityHint("Swipe to remove")
            }
            .onDelete { offsets in
                let bound = controls.bindings.bindings(for: action)
                for index in offsets where bound.indices.contains(index) {
                    controls.remove(bound[index].input)
                }
            }
            Button("Add Button", systemImage: "plus") { capturingAction = action }
                .accessibilityIdentifier("pageTurn.add.\(action.rawValue)")
        } header: {
            HStack(spacing: 0) {
                Label(action.title, systemImage: action.systemImage)
                if action == .nextPage {
                    ReaderSettingInfo(
                        title: action.title,
                        message: "Next and previous follow the reading direction. In right-to-left manga, Next Page moves left."
                    )
                }
            }
        }
        .themedListRow()
    }
}

/// Waits for one press from any keyboard, controller or Apple Pencil and
/// binds it to `action`.
private struct ReaderRemoteCaptureSheet: View {
    let action: ReaderRemoteAction
    let controls: ReaderRemoteControls
    @Environment(\.dismiss) private var dismiss
    @State private var conflict: (event: ReaderRemoteEvent, current: ReaderRemoteAction)?
    @State private var alreadyBound: ReaderRemoteEvent?

    private var prompt: String {
        UIDevice.current.userInterfaceIdiom == .pad
            ? "Press a key, a page turner or controller button, or double-tap or squeeze Apple Pencil."
            : "Press a key, a page turner or controller button."
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Spacer()
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 44))
                    .foregroundStyle(.tint)
                    .symbolEffect(.pulse, isActive: conflict == nil)
                if let conflict {
                    conflictPrompt(conflict.event, current: conflict.current)
                } else {
                    Text("Waiting for a press…")
                        .font(.title3.weight(.semibold))
                    Text(prompt)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    if let alreadyBound {
                        Text("\(alreadyBound.label) already does \(action.title).")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                ReaderPencilInteractionView { gesture in controls.receive(gesture.event) }
                    .ignoresSafeArea()
            }
            .navigationTitle(action.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
        .onAppear { controls.beginCapture(received) }
        .onDisappear { controls.endCapture() }
    }

    private func conflictPrompt(_ event: ReaderRemoteEvent, current: ReaderRemoteAction) -> some View {
        VStack(spacing: 12) {
            Text("\(event.label) already does \(current.title).")
                .font(.headline)
                .multilineTextAlignment(.center)
            Button("Use for \(action.title) Instead") {
                controls.bind(event, to: action)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            Button("Try Another Button") { conflict = nil }
        }
    }

    private func received(_ event: ReaderRemoteEvent) {
        guard conflict == nil else { return }
        switch ReaderRemoteCapture.outcome(for: event.input, action: action, bindings: controls.bindings) {
        case .bind:
            controls.bind(event, to: action)
            dismiss()
        case .alreadyBound:
            alreadyBound = event
        case .boundElsewhere(let current):
            conflict = (event, current)
        }
    }
}

/// What capturing a press for an action should do.
enum ReaderRemoteCapture: Equatable {
    case bind
    case alreadyBound
    case boundElsewhere(ReaderRemoteAction)

    static func outcome(for input: ReaderRemoteInput, action: ReaderRemoteAction,
                        bindings: ReaderRemoteBindings) -> ReaderRemoteCapture {
        switch bindings.action(for: input) {
        case nil: .bind
        case action?: .alreadyBound
        case let other?: .boundElsewhere(other)
        }
    }
}
