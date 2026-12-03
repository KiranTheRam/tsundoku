import Foundation

struct KavitaPasswordSignIn {
    struct IssuedKey: Sendable {
        let value: String
        fileprivate let id: Int
        fileprivate let token: String
    }

    private struct Login: Decodable {
        let token: String
    }

    private struct AuthKey: Decodable {
        let id: Int
        let key: String
    }

    let baseURL: URL
    let session: URLSession

    init(baseURL: URL, session: URLSession? = nil) {
        self.baseURL = baseURL
        self.session = session ?? URLSession(configuration: .ephemeral)
    }

    func createKey(username: String, password: String, name: String) async throws -> IssuedKey {
        let login = try await send("login", method: "POST", body: [
            "username": username,
            "password": password,
        ])
        guard let token = try? JSONDecoder().decode(Login.self, from: login).token,
              !token.isEmpty else { throw KavitaClientError.invalidResponse }

        let data = try await send("create-auth-key", method: "POST", token: token, body: [
            "name": name,
            "keyLength": 32,
        ])
        guard let key = try? JSONDecoder().decode(AuthKey.self, from: data),
              key.id > 0, !key.key.isEmpty else { throw KavitaClientError.invalidResponse }
        return IssuedKey(value: key.key, id: key.id, token: token)
    }

    func revoke(_ key: IssuedKey) async throws {
        _ = try await send("auth-key", method: "DELETE", token: key.token,
                           query: [.init(name: "authKeyId", value: String(key.id))])
    }

    private func send(
        _ operation: String,
        method: String,
        token: String? = nil,
        body: [String: Any]? = nil,
        query: [URLQueryItem] = []
    ) async throws -> Data {
        let endpoint = baseURL.appending(path: "api").appending(path: "Account").appending(path: operation)
        guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            throw KavitaClientError.invalidResponse
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw KavitaClientError.invalidResponse }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        // Never follow a redirect with a password or a temporary bearer token.
        let (data, response) = try await session.data(for: request, delegate: RejectRedirects())
        guard let http = response as? HTTPURLResponse else { throw KavitaClientError.invalidResponse }
        switch http.statusCode {
        case 200..<300: return data
        case 300..<400: throw KavitaPasswordSignInError.redirect
        case 400, 401, 403:
            throw token == nil ? KavitaPasswordSignInError.loginRejected : KavitaPasswordSignInError.keyCreationRejected
        case 404, 405: throw KavitaPasswordSignInError.unavailable
        case 429: throw ContentServerRateLimitError(providerName: "Kavita", response: http)
        default: throw KavitaPasswordSignInError.server(http.statusCode)
        }
    }

    private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }
}

enum KavitaPasswordSignInError: LocalizedError, Equatable {
    case loginRejected
    case keyCreationRejected
    case unavailable
    case redirect
    case server(Int)

    var errorDescription: String? {
        switch self {
        case .loginRejected:
            "Kavita rejected the sign-in. Check your username and password, or use an Auth Key if password sign-in is disabled."
        case .keyCreationRejected:
            "Kavita couldn’t create an Auth Key for this account. Try signing in with an existing Auth Key."
        case .unavailable:
            "This server doesn’t support setting up Tsundoku with a password. Try an Auth Key or OPDS URL."
        case .redirect:
            "Kavita redirected the sign-in. Enter the final Kavita server URL and try again."
        case .server(let status):
            "Kavita returned HTTP \(status) during setup. Try again or use an Auth Key."
        }
    }
}
