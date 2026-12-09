#!/usr/bin/env swift
// App Store Connect helper used by local release steps and GitHub Actions.
//
//   swift Scripts/asc.swift next-build-number
//   swift Scripts/asc.swift distribute --build 164 --group "Ram" [--notes "text"]
//   swift Scripts/asc.swift testflight-state --build 164
//
// Credentials come from the environment and are never printed:
//   ASC_KEY_ID, ASC_ISSUER_ID   API key ID and issuer ID
//   ASC_KEY_PATH                path to the AuthKey_<ID>.p8 file
//   ASC_APP_ID                  App Store Connect app ID (defaults to Tsundoku's)
// Locally these can live in Config/AppStoreConnect.env (gitignored).

import CryptoKit
import Foundation

struct Failure: Error, CustomStringConvertible { let description: String }

func env(_ name: String) throws -> String {
    guard let value = ProcessInfo.processInfo.environment[name], !value.isEmpty else {
        throw Failure(description: "\(name) is not set")
    }
    return value
}

func base64URL(_ data: Data) -> String {
    data.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

func makeToken() throws -> String {
    let keyID = try env("ASC_KEY_ID")
    let issuer = try env("ASC_ISSUER_ID")
    let pem = try String(contentsOfFile: try env("ASC_KEY_PATH"), encoding: .utf8)
    let key = try P256.Signing.PrivateKey(pemRepresentation: pem)
    let now = Int(Date().timeIntervalSince1970)
    let header = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": keyID, "typ": "JWT"])
    let payload = try JSONSerialization.data(withJSONObject: [
        "iss": issuer, "iat": now, "exp": now + 1_200, "aud": "appstoreconnect-v1",
    ])
    let signingInput = base64URL(header) + "." + base64URL(payload)
    let signature = try key.signature(for: Data(signingInput.utf8)).rawRepresentation
    return signingInput + "." + base64URL(signature)
}

let appID = ProcessInfo.processInfo.environment["ASC_APP_ID"].flatMap { $0.isEmpty ? nil : $0 } ?? "6791371915"
@discardableResult
func api(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> [String: Any] {
    let url = path.hasPrefix("https://") ? URL(string: path)! : URL(string: "https://api.appstoreconnect.apple.com" + path)!
    var request = URLRequest(url: url)
    request.httpMethod = method
    request.setValue("Bearer \(try makeToken())", forHTTPHeaderField: "Authorization")
    if let body {
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
    }
    let (data, response) = try await URLSession.shared.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard (200..<300).contains(status) else {
        let detail = String(data: data, encoding: .utf8) ?? ""
        throw Failure(description: "\(method) \(url.path) returned HTTP \(status): \(detail.prefix(600))")
    }
    if data.isEmpty { return [:] }
    return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
}

func items(_ json: [String: Any]) -> [[String: Any]] { json["data"] as? [[String: Any]] ?? [] }
func attributes(_ item: [String: Any]) -> [String: Any] { item["attributes"] as? [String: Any] ?? [:] }

func query(_ pairs: [(String, String)]) -> String {
    var components = URLComponents()
    components.queryItems = pairs.map { URLQueryItem(name: $0.0, value: $0.1) }
    return components.percentEncodedQuery ?? ""
}

/// Highest CFBundleVersion uploaded for the app, across every version train.
func latestBuildNumber() async throws -> Int {
    var next: String? = "/v1/builds?" + query([
        ("filter[app]", appID), ("sort", "-uploadedDate"), ("limit", "200"), ("fields[builds]", "version"),
    ])
    var highest = 0
    var pages = 0
    while let path = next, pages < 3 {
        let json = try await api("GET", path)
        for build in items(json) {
            if let number = Int(attributes(build)["version"] as? String ?? "") { highest = max(highest, number) }
        }
        next = (json["links"] as? [String: Any])?["next"] as? String
        pages += 1
    }
    return highest
}

func argument(_ name: String, in args: [String]) -> String? {
    guard let index = args.firstIndex(of: name), index + 1 < args.count else { return nil }
    return args[index + 1]
}

func distribute(build: String, group: String, notes: String?) async throws {
    // 1. Find the group.
    let groups = items(try await api("GET", "/v1/betaGroups?" + query([("filter[app]", appID), ("filter[name]", group)])))
    guard let groupItem = groups.first(where: { attributes($0)["name"] as? String == group }),
          let groupID = groupItem["id"] as? String
    else { throw Failure(description: "No TestFlight group named \"\(group)\"") }

    // 2. Wait for the build to appear and finish App Store Connect's
    // processing. One deadline (90 minutes) covers this and step 4.
    let deadline = Date().addingTimeInterval(90 * 60)
    var buildID: String?
    while Date() < deadline {
        let found = items(try await api("GET", "/v1/builds?" + query([
            ("filter[app]", appID), ("filter[version]", build), ("fields[builds]", "version,processingState"),
        ])))
        if let item = found.first {
            let state = attributes(item)["processingState"] as? String ?? "?"
            if state == "VALID" { buildID = item["id"] as? String; break }
            if state == "FAILED" || state == "INVALID" { throw Failure(description: "Build \(build) is \(state)") }
            print("Build \(build): \(state)")
        } else {
            print("Build \(build): not visible in App Store Connect yet")
        }
        try await Task.sleep(for: .seconds(60))
    }
    guard let buildID else { throw Failure(description: "Timed out waiting for build \(build) to process") }

    // 3. What to Test notes.
    if let notes, !notes.isEmpty {
        let existing = items(try await api("GET", "/v1/builds/\(buildID)/betaBuildLocalizations"))
        if let localization = existing.first, let id = localization["id"] as? String {
            try await api("PATCH", "/v1/betaBuildLocalizations/\(id)", body: ["data": [
                "type": "betaBuildLocalizations", "id": id, "attributes": ["whatsNew": notes],
            ]])
        } else {
            try await api("POST", "/v1/betaBuildLocalizations", body: ["data": [
                "type": "betaBuildLocalizations",
                "attributes": ["locale": "en-US", "whatsNew": notes],
                "relationships": ["build": ["data": ["type": "builds", "id": buildID]]],
            ]])
        }
    }

    // 4. Wait for TestFlight's own processing. App Store Connect reports a
    // build VALID within minutes of the upload, but TestFlight keeps
    // processing it (internalBuildState PROCESSING) for often 10 to 40 more,
    // and until then adding it to a group fails with HTTP 404.
    let started = Date()
    while Date() < deadline {
        let state = try await testFlightState(buildID: buildID)
        if state == "MISSING_EXPORT_COMPLIANCE" {
            throw Failure(description: "Build \(build) needs export compliance answered in App Store Connect")
        }
        if state != "PROCESSING" && state != "?" { break }
        let minutes = Int(Date().timeIntervalSince(started) / 60)
        print("Build \(build): TestFlight is still processing it (\(minutes) min since it became VALID)")
        try await Task.sleep(for: .seconds(60))
    }

    // 5. Add the build to the group, allowing a few minutes for the group
    // link to catch up with the processing state.
    var attempt = 0
    while true {
        do {
            try await api("POST", "/v1/builds/\(buildID)/relationships/betaGroups", body: [
                "data": [["type": "betaGroups", "id": groupID]],
            ])
            break
        } catch let failure as Failure where failure.description.contains("HTTP 404") && attempt < 10 && Date() < deadline {
            attempt += 1
            print("Build \(build): TestFlight is not ready to add it to \"\(group)\" yet (attempt \(attempt))")
            try await Task.sleep(for: .seconds(60))
        }
    }
    print("Build \(build) is available to TestFlight group \"\(group)\"")
}

/// TestFlight's own state for a build (`buildBetaDetails.internalBuildState`),
/// such as PROCESSING or READY_FOR_BETA_TESTING.
func testFlightState(buildID: String) async throws -> String {
    let detail = try await api("GET", "/v1/builds/\(buildID)/buildBetaDetail")
    let data = detail["data"] as? [String: Any] ?? [:]
    return attributes(data)["internalBuildState"] as? String ?? "?"
}

func buildID(number: String) async throws -> String? {
    let found = items(try await api("GET", "/v1/builds?" + query([
        ("filter[app]", appID), ("filter[version]", number), ("fields[builds]", "version"),
    ])))
    return found.first?["id"] as? String
}

let args = Array(CommandLine.arguments.dropFirst())
do {
    switch args.first {
    case "latest-build-number":
        print(try await latestBuildNumber())
    case "next-build-number":
        print(try await latestBuildNumber() + 1)
    case "testflight-state":
        guard let build = argument("--build", in: args) else {
            throw Failure(description: "usage: testflight-state --build N")
        }
        guard let id = try await buildID(number: build) else { throw Failure(description: "No build \(build)") }
        print(try await testFlightState(buildID: id))
    case "distribute":
        guard let build = argument("--build", in: args), let group = argument("--group", in: args) else {
            throw Failure(description: "usage: distribute --build N --group NAME [--notes TEXT]")
        }
        try await distribute(build: build, group: group, notes: argument("--notes", in: args))
    default:
        throw Failure(description: "usage: asc.swift latest-build-number | next-build-number | distribute --build N --group NAME [--notes TEXT]")
    }
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
}
