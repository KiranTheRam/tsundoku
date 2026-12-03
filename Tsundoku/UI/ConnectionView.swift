import SwiftUI

struct ConnectionSetupPresentation: Equatable {
    enum Indicator: Equatable {
        case progress
        case symbol(String)
    }

    let message: String
    let indicator: Indicator

    init(
        cloudStatus: AppState.CloudSyncStatus,
        setupStatus: AppState.SetupSyncStatus
    ) {
        switch setupStatus {
        case .checking:
            message = "Checking iCloud and iCloud Keychain for setup from another device. You can also add a server manually."
            indicator = .progress
        case .waitingForCredentials:
            message = "Your server setup was found. Waiting for its credential to arrive from iCloud Keychain."
            indicator = .symbol("key.icloud")
        case .ready:
            message = "Your existing server setup is available on this device."
            indicator = .symbol("checkmark.icloud")
        case .noSetupFound:
            switch cloudStatus {
            case .noAccount:
                message = "No setup data from other devices was found. Make sure you’re signed in to iCloud and have iCloud Keychain enabled, then check again."
                indicator = .symbol("exclamationmark.icloud")
            case .restricted, .temporarilyUnavailable, .failed:
                message = "iCloud setup is temporarily unavailable. You can retry or add a server manually."
                indicator = .symbol("exclamationmark.icloud")
            case .checking, .available:
                message = "No setup data from other devices was found. Make sure you’re signed in to iCloud and have iCloud Keychain enabled, then check again."
                indicator = .symbol("icloud")
            }
        }
    }
}

struct ConnectionView: View {
    private enum SignInMethod: String, CaseIterable {
        case password = "Username & Password"
        case authKey = "Auth Key"
    }

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = ""
    @State private var signInMethod = SignInMethod.password
    @State private var username = ""
    @State private var password = ""
    @State private var authKey = ""
    @State private var isConnecting = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section("Existing setup") {
                HStack(spacing: 12) {
                    switch existingSetupPresentation.indicator {
                    case .progress:
                        ProgressView()
                    case .symbol(let name):
                        Image(systemName: name)
                            .foregroundStyle(.tint)
                            .accessibilityHidden(true)
                    }
                    Text(existingSetupPresentation.message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Button("Check Again", systemImage: "arrow.clockwise.icloud") {
                    appState.beginSetupReconciliation()
                }
                .disabled(appState.setupSyncStatus == .checking)
                .accessibilityIdentifier("connection.checkSyncedSetup")
            }

            Section {
                TextField("Server name (optional)", text: $name)
                TextField("https://kavita.example.com", text: $url)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .accessibilityIdentifier("connection.serverURL")
                    .onChange(of: url) {
                        if (try? KavitaURLParser.parse(url).pastedAuthKey) != nil { signInMethod = .authKey }
                    }
            } header: { Text("Kavita server") }
                .disabled(isConnecting)

            Section {
                Picker("Sign-in method", selection: $signInMethod) {
                    ForEach(SignInMethod.allCases, id: \.self) { method in
                        Text(method.rawValue).tag(method)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: signInMethod) {
                    if signInMethod == .authKey { password = "" }
                }

                switch signInMethod {
                case .password:
                    TextField("Username", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("connection.username")
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .accessibilityIdentifier("connection.password")
                    Text("Tsundoku uses your password once to create an Auth Key in Kavita.")
                        .font(.footnote).foregroundStyle(.secondary)
                case .authKey:
                    SecureField("Auth Key", text: $authKey)
                        .accessibilityIdentifier("connection.authKey")
                    Text("Use an Auth Key from Kavita settings, or paste your full Kavita OPDS URL in the server URL field.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .disabled(isConnecting)

            if url.lowercased().hasPrefix("http://") {
                Section {
                    Label("LAN HTTP exposes your credentials and reading activity to the local network.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }

            Section {
                Button {
                    connect()
                } label: {
                    HStack {
                        Text("Connect")
                        Spacer()
                        if isConnecting { ProgressView() }
                    }
                }
                .disabled(isConnecting || url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !hasAuthenticationInput)
                .accessibilityIdentifier("connection.connect")
            }
        }
        .themedScrollContent()
        .navigationTitle("Add Server")
        .alert("Couldn’t connect", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "Unknown error") }
    }

    private func connect() {
        let signIn: AppState.ServerSignIn = switch signInMethod {
        case .password: .password(username: username, password: password)
        case .authKey: .authKey(authKey)
        }
        isConnecting = true
        Task {
            do {
                try await appState.addServer(
                    name: name,
                    urlInput: url,
                    signIn: signIn
                )
                password = ""
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isConnecting = false
        }
    }

    private var hasAuthenticationInput: Bool {
        switch signInMethod {
        case .password:
            !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
        case .authKey:
            !authKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || (try? KavitaURLParser.parse(url).pastedAuthKey) != nil
        }
    }

    private var existingSetupPresentation: ConnectionSetupPresentation {
        ConnectionSetupPresentation(
            cloudStatus: appState.cloudSyncStatus,
            setupStatus: appState.setupSyncStatus
        )
    }
}
