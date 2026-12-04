import Foundation

struct CatalogLibraryID: Hashable, Sendable {
    let serverID: ServerID
    let remoteID: String
}

struct CatalogLibrary: Hashable, Identifiable, Sendable {
    let id: CatalogLibraryID
    let name: String
    let title: String

    init(library: Library, profile: ServerProfile, showServerNames: Bool) {
        id = CatalogLibraryID(serverID: profile.id, remoteID: library.id)
        title = library.name
        name = showServerNames ? "\(library.name) · \(profile.name)" : library.name
    }
}

enum ServerCatalog {
    struct Response<Value: Sendable>: Sendable {
        let serverID: ServerID
        let result: Result<Value, Error>
    }

    /// A failure on one server must not discard responses from the others.
    static func fetch<Value: Sendable>(
        _ clients: [ServerClient],
        operation: @escaping @Sendable (ServerClient) async throws -> Value
    ) async -> [Response<Value>] {
        await withTaskGroup(of: Response<Value>.self) { group in
            for client in clients {
                group.addTask {
                    do {
                        return Response(serverID: client.profile.id, result: .success(try await operation(client)))
                    } catch {
                        return Response(serverID: client.profile.id, result: .failure(error))
                    }
                }
            }
            var results: [Response<Value>] = []
            for await result in group { results.append(result) }
            let positions = Dictionary(uniqueKeysWithValues: clients.enumerated().map { ($0.element.profile.id, $0.offset) })
            return results.sorted { positions[$0.serverID, default: 0] < positions[$1.serverID, default: 0] }
        }
    }
}

extension AppState {
    var catalogLibraries: [CatalogLibrary] {
        let profiles = catalogProfiles
        return profiles.flatMap { profile in
            cachedLibraries(for: profile.id).filter { !$0.unavailable }.map {
                CatalogLibrary(library: $0, profile: profile, showServerNames: profiles.count > 1)
            }
        }
    }

    func refreshCatalogLibraries() async {
        let responses = await ServerCatalog.fetch(catalogClients) { try await $0.libraries() }
        guard !Task.isCancelled else { return }
        for response in responses where catalogServerIDs.contains(response.serverID.description) {
            if case .success(let libraries) = response.result { cacheLibraries(libraries, for: response.serverID) }
        }
    }
}
