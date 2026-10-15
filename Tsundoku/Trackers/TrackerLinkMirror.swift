import Foundation

/// Keeps full-snapshot encoding off the UI actor and serializes writes so an
/// older, slower snapshot cannot overwrite a newer link decision.
actor TrackerLinkMirror {
    private var latestRevision = 0
    private var tail: Task<Void, Error>?

    func save<Value: Encodable & Sendable>(_ snapshot: Value, revision: Int,
                                          credentials: any TrackerCredentialStoring) async throws {
        guard revision > latestRevision else { return }
        latestRevision = revision
        let previous = tail
        let job = Task(priority: .utility) {
            if let previous { _ = try? await previous.value }
            let data = try JSONEncoder().encode(snapshot)
            guard let value = String(data: data, encoding: .utf8) else { throw TrackerClientError.invalidResponse }
            try await credentials.saveTrackerValue(value, kind: .trackerLinks, account: "default")
        }
        tail = job
        defer { if revision == latestRevision { tail = nil } }
        try await job.value
    }
}
