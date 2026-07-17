import SwiftUI

struct ConnectionView: View {
    enum Authentication: String, CaseIterable, Identifiable {
        case apiKey = "API Key"
        case password = "Email & Password"
        var id: String { rawValue }
    }

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = ""
    @State private var authentication: Authentication = .apiKey
    @State private var apiKey = ""
    @State private var email = ""
    @State private var password = ""
    @State private var isConnecting = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                TextField("Server name", text: $name)
                TextField("https://komga.example.com", text: $url)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
            } header: { Text("Komga server") }

            Section {
                Picker("Authentication", selection: $authentication) {
                    ForEach(Authentication.allCases) { Text($0.rawValue).tag($0) }
                }
                if authentication == .apiKey {
                    SecureField("API key", text: $apiKey)
                } else {
                    TextField("Email", text: $email).textContentType(.username).textInputAutocapitalization(.never)
                    SecureField("Password", text: $password).textContentType(.password)
                    Text("Your password is used once to create a device-specific API key, then discarded.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }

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
                .disabled(isConnecting || url.isEmpty || (authentication == .apiKey ? apiKey.isEmpty : email.isEmpty || password.isEmpty))
            }
        }
        .navigationTitle("Connect to Komga")
        .alert("Couldn’t connect", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "Unknown error") }
    }

    private func connect() {
        isConnecting = true
        Task {
            do {
                try await appState.addServer(
                    name: name,
                    urlInput: url,
                    apiKey: authentication == .apiKey ? apiKey : nil,
                    email: authentication == .password ? email : nil,
                    password: authentication == .password ? password : nil
                )
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isConnecting = false
        }
    }
}

