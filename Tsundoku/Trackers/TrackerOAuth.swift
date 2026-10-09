import AuthenticationServices
import Foundation
import Security
import UIKit

struct TrackerOAuthTokens: Equatable, Sendable {
    let accessToken: String
    let refreshToken: String?
    let expiresAt: Date?
}

enum TrackerOAuthError: LocalizedError, Equatable, Sendable {
    case authorizationInProgress
    case wrongCallback
    case missingState
    case mismatchedState
    case expiredAttempt
    case replayedAttempt
    case missingCredential
    case providerRejected(String)

    var errorDescription: String? {
        switch self {
        case .authorizationInProgress:
            "A tracker sign-in is already in progress."
        case .wrongCallback:
            "The sign-in response was intended for a different tracker."
        case .missingState, .mismatchedState:
            "The sign-in response could not be verified. Please try again."
        case .expiredAttempt:
            "The sign-in attempt expired. Please try again."
        case .replayedAttempt:
            "That sign-in response has already been used. Please start again."
        case .missingCredential:
            "The tracker did not return the authorization credential."
        case .providerRejected(let message):
            message
        }
    }
}

struct TrackerOAuthAttempt: Sendable {
    static let lifetime: TimeInterval = 10 * 60

    let service: TrackerService
    let state: String
    let createdAt: Date
    private(set) var isConsumed = false

    mutating func consumeCallback(
        _ url: URL,
        now: Date,
        requiredCredential: String
    ) throws -> [String: String] {
        guard !isConsumed else { throw TrackerOAuthError.replayedAttempt }
        isConsumed = true
        guard now.timeIntervalSince(createdAt) <= Self.lifetime else {
            throw TrackerOAuthError.expiredAttempt
        }
        guard TrackerOAuth.isCallback(url, for: service) else {
            throw TrackerOAuthError.wrongCallback
        }

        let parameters = TrackerOAuth.callbackParameters(from: url)
        guard let returnedState = parameters["state"], !returnedState.isEmpty else {
            throw TrackerOAuthError.missingState
        }
        guard returnedState == state else { throw TrackerOAuthError.mismatchedState }
        if let rawMessage = parameters["error_description"] ?? parameters["error"] {
            throw TrackerOAuthError.providerRejected(Self.sanitized(rawMessage))
        }
        guard let credential = parameters[requiredCredential], !credential.isEmpty else {
            throw TrackerOAuthError.missingCredential
        }
        return parameters
    }

    private static func sanitized(_ message: String) -> String {
        let singleLine = message
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return singleLine.isEmpty ? "The tracker rejected the sign-in request." : String(singleLine.prefix(240))
    }
}

@MainActor
protocol TrackerOAuthAuthorizing: AnyObject {
    func authenticateAniList(clientID: String) async throws -> TrackerOAuthTokens
    func authenticateMAL(clientID: String) async throws -> TrackerOAuthTokens
    func cancel()
}

@MainActor
final class TrackerOAuth: NSObject, TrackerOAuthAuthorizing, ASWebAuthenticationPresentationContextProviding {
    private let transport: URLSession
    private let now: () -> Date
    private let stateGenerator: () -> String
    private var webSession: ASWebAuthenticationSession?
    private var activeAttempt: TrackerOAuthAttempt?

    init(
        transport: URLSession = .shared,
        now: @escaping () -> Date = Date.init,
        stateGenerator: @escaping () -> String = TrackerOAuth.randomState
    ) {
        self.transport = transport
        self.now = now
        self.stateGenerator = stateGenerator
    }

    func authenticateAniList(clientID: String) async throws -> TrackerOAuthTokens {
        let id = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { throw TrackerClientError.notConfigured("AniList") }
        var attempt = try beginAttempt(for: .aniList)
        defer { finishAttempt() }

        let callback = try await authenticate(url: Self.aniListAuthorizationURL(clientID: id, state: attempt.state))
        let parameters = try attempt.consumeCallback(callback, now: now(), requiredCredential: "access_token")
        guard let token = parameters["access_token"] else { throw TrackerOAuthError.missingCredential }
        return TrackerOAuthTokens(
            accessToken: token,
            refreshToken: nil,
            expiresAt: Self.expiration(parameters: parameters, token: token, now: now())
        )
    }

    func authenticateMAL(clientID: String) async throws -> TrackerOAuthTokens {
        let id = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { throw TrackerClientError.notConfigured("MyAnimeList") }
        var attempt = try beginAttempt(for: .myAnimeList)
        defer { finishAttempt() }

        let verifier = Self.randomState()
        let authorizationURL = Self.malAuthorizationURL(
            clientID: id,
            state: attempt.state,
            codeChallenge: verifier
        )
        let callback = try await authenticate(url: authorizationURL)
        let parameters = try attempt.consumeCallback(callback, now: now(), requiredCredential: "code")
        guard let code = parameters["code"] else { throw TrackerOAuthError.missingCredential }
        let request = Self.malTokenRequest(clientID: id, code: code, verifier: verifier)
        let (data, response) = try await transport.data(for: request)
        try validateOAuthResponse(response, data: data, redacting: [code], invalidGrantRequiresReconnect: false)
        return try Self.decodeMALTokenResponse(data, now: now())
    }

    nonisolated static func refreshMAL(
        clientID: String,
        refreshToken: String,
        transport: URLSession = .shared,
        now: @Sendable () -> Date = Date.init
    ) async throws -> TrackerOAuthTokens {
        guard !clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TrackerClientError.notConfigured("MyAnimeList")
        }
        let request = malRefreshRequest(clientID: clientID, refreshToken: refreshToken)
        let (data, response) = try await transport.data(for: request)
        try validateOAuthResponse(
            response,
            data: data,
            redacting: [refreshToken],
            invalidGrantRequiresReconnect: true
        )
        return try decodeMALTokenResponse(data, now: now())
    }

    func cancel() {
        webSession?.cancel()
    }

    nonisolated static func malAuthorizationURL(clientID: String, state: String, codeChallenge: String) -> URL {
        var components = URLComponents(string: "https://myanimelist.net/v1/oauth2/authorize")!
        components.queryItems = [
            .init(name: "response_type", value: "code"),
            .init(name: "client_id", value: clientID),
            .init(name: "code_challenge", value: codeChallenge),
            .init(name: "code_challenge_method", value: "plain"),
            .init(name: "redirect_uri", value: callbackURL(for: .myAnimeList).absoluteString),
            .init(name: "state", value: state)
        ]
        return components.url!
    }

    nonisolated static func malTokenRequest(clientID: String, code: String, verifier: String) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://myanimelist.net/v1/oauth2/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [
            .init(name: "client_id", value: clientID),
            .init(name: "code", value: code),
            .init(name: "code_verifier", value: verifier),
            .init(name: "grant_type", value: "authorization_code"),
            .init(name: "redirect_uri", value: callbackURL(for: .myAnimeList).absoluteString)
        ]
        request.httpBody = form.percentEncodedQuery?.data(using: .utf8)
        return request
    }

    nonisolated static func malRefreshRequest(clientID: String, refreshToken: String) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://myanimelist.net/v1/oauth2/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [
            .init(name: "client_id", value: clientID),
            .init(name: "grant_type", value: "refresh_token"),
            .init(name: "refresh_token", value: refreshToken)
        ]
        request.httpBody = form.percentEncodedQuery?.data(using: .utf8)
        return request
    }

    nonisolated static func aniListAuthorizationURL(clientID: String, state: String) -> URL {
        var components = URLComponents(string: "https://anilist.co/api/v2/oauth/authorize")!
        // AniList redirects to the URI registered for this client. Supplying a
        // second redirect_uri value here can be rejected after approval.
        components.queryItems = [
            .init(name: "client_id", value: clientID),
            .init(name: "response_type", value: "token"),
            .init(name: "state", value: state)
        ]
        return components.url!
    }

    nonisolated static func callbackURL(for service: TrackerService) -> URL {
        URL(string: service == .aniList ? "komgareader://oauth/anilist" : "komgareader://oauth/mal")!
    }

    nonisolated static func isCallback(_ url: URL, for service: TrackerService) -> Bool {
        url.scheme?.lowercased() == "komgareader"
            && url.host?.lowercased() == "oauth"
            && url.path == (service == .aniList ? "/anilist" : "/mal")
    }

    nonisolated static func callbackParameters(from url: URL) -> [String: String] {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return [:] }
        var items = components.queryItems ?? []
        if let fragment = components.fragment {
            items += URLComponents(string: "?\(fragment)")?.queryItems ?? []
        }
        return Dictionary(items.compactMap { item in
            item.value.map { (item.name, $0) }
        }, uniquingKeysWith: { _, latest in latest })
    }

    nonisolated static func randomState() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "Secure random generation failed.")
        return Data(bytes).base64URLEncodedString()
    }

    nonisolated static func expiration(parameters: [String: String], token: String, now: Date) -> Date? {
        if let value = parameters["expires_in"].flatMap(TimeInterval.init), value > 0 {
            return now.addingTimeInterval(value)
        }
        return jwtExpiration(token)
    }

    private func beginAttempt(for service: TrackerService) throws -> TrackerOAuthAttempt {
        guard activeAttempt == nil, webSession == nil else { throw TrackerOAuthError.authorizationInProgress }
        let attempt = TrackerOAuthAttempt(service: service, state: stateGenerator(), createdAt: now())
        activeAttempt = attempt
        return attempt
    }

    private func finishAttempt() {
        activeAttempt = nil
        webSession = nil
    }

    private func authenticate(url: URL) async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let session = ASWebAuthenticationSession(
                    url: url,
                    callback: .customScheme("komgareader")
                ) { [weak self] url, error in
                    Task { @MainActor in
                        self?.webSession = nil
                        if let error {
                            let nsError = error as NSError
                            if nsError.domain == ASWebAuthenticationSessionError.errorDomain,
                               nsError.code == ASWebAuthenticationSessionError.Code.canceledLogin.rawValue {
                                continuation.resume(throwing: CancellationError())
                            } else {
                                continuation.resume(throwing: error)
                            }
                        } else if let url {
                            continuation.resume(returning: url)
                        } else {
                            continuation.resume(throwing: TrackerClientError.invalidResponse)
                        }
                    }
                }
                session.presentationContextProvider = self
                session.prefersEphemeralWebBrowserSession = false
                webSession = session
                if !session.start() {
                    webSession = nil
                    continuation.resume(throwing: TrackerClientError.service("The sign-in session could not be started."))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel() }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        if let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first {
            return window
        }
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            preconditionFailure("Tracker authentication requires an active window scene.")
        }
        return ASPresentationAnchor(windowScene: scene)
    }

    private nonisolated static func decodeMALTokenResponse(_ data: Data, now: Date) throws -> TrackerOAuthTokens {
        let token: MALTokenResponse
        do {
            token = try JSONDecoder().decode(MALTokenResponse.self, from: data)
        } catch {
            throw TrackerClientError.invalidResponse
        }
        guard !token.accessToken.isEmpty else { throw TrackerClientError.invalidResponse }
        let expiresAt = token.expiresIn.flatMap { $0 > 0 ? now.addingTimeInterval($0) : nil }
            ?? jwtExpiration(token.accessToken)
        return TrackerOAuthTokens(
            accessToken: token.accessToken,
            refreshToken: token.refreshToken,
            expiresAt: expiresAt
        )
    }

    private nonisolated static func jwtExpiration(_ token: String) -> Date? {
        let pieces = token.split(separator: ".", omittingEmptySubsequences: false)
        guard pieces.count == 3,
              let data = Data(base64URLEncoded: String(pieces[1])),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let expiration = object["exp"] as? NSNumber else { return nil }
        return Date(timeIntervalSince1970: expiration.doubleValue)
    }
}

private func validateOAuthResponse(
    _ response: URLResponse,
    data: Data,
    redacting secrets: [String],
    invalidGrantRequiresReconnect: Bool
) throws {
    guard let http = response as? HTTPURLResponse else { throw TrackerClientError.invalidResponse }
    guard (200..<300).contains(http.statusCode) else {
        let response = try? JSONDecoder().decode(OAuthErrorResponse.self, from: data)
        let rawMessage = response?.errorDescription ?? response?.error
            ?? "The tracker rejected the authorization request."
        let message = secrets.filter { !$0.isEmpty }.reduce(rawMessage) { value, secret in
            value.replacingOccurrences(of: secret, with: "[redacted]")
        }
        if invalidGrantRequiresReconnect,
           (http.statusCode == 400 || http.statusCode == 401),
           ["invalid_grant", "invalid_token"].contains(response?.error.lowercased() ?? "") {
            throw TrackerClientError.authentication("MyAnimeList authorization expired. Reconnect the account.")
        }
        switch http.statusCode {
        case 408, 425, 429, 500...599:
            throw TrackerClientError.transient(message)
        case 401, 403:
            throw TrackerClientError.authentication(message)
        default:
            throw TrackerClientError.service(message)
        }
    }
}

private struct OAuthErrorResponse: Decodable {
    let error: String
    let errorDescription: String?

    enum CodingKeys: String, CodingKey {
        case error
        case errorDescription = "error_description"
    }
}

private struct MALTokenResponse: Decodable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: TimeInterval?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
    }
}

private extension Data {
    init?(base64URLEncoded value: String) {
        var base64 = value.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        self.init(base64Encoded: base64)
    }

    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
