import Foundation

struct CatalogLibraryID: Hashable, Sendable {
    let serverID: ServerID
    let remoteID: String
}

enum CatalogLibraryFilter: Hashable, Sendable {
    case all
    case server(ServerID)
    case library(CatalogLibraryID)

    var serverID: ServerID? {
        switch self {
        case .all: nil
        case .server(let id): id
        case .library(let id): id.serverID
        }
    }

    var libraryID: CatalogLibraryID? {
        if case .library(let id) = self { return id }
        return nil
    }

    func fallback(afterRefreshing refreshed: Set<ServerID>, libraries: [CatalogLibrary]) -> Self? {
        guard let libraryID, refreshed.contains(libraryID.serverID),
              !libraries.contains(where: { $0.id == libraryID }) else { return nil }
        return .server(libraryID.serverID)
    }
}

struct CatalogLibraryConfiguration: Equatable {
    let serverIDs: Set<String>
    let initialFilter: CatalogLibraryFilter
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
        onResponse: (@MainActor @Sendable (Response<Value>) -> Void)? = nil,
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
            for await result in group {
                if !Task.isCancelled { await onResponse?(result) }
                results.append(result)
            }
            let positions = Dictionary(uniqueKeysWithValues: clients.enumerated().map { ($0.element.profile.id, $0.offset) })
            return results.sorted { positions[$0.serverID, default: 0] < positions[$1.serverID, default: 0] }
        }
    }
}

extension AppState {
    func catalogLibraryConfiguration(downloads: Bool = false) -> CatalogLibraryConfiguration {
        let filter: CatalogLibraryFilter
        if let server = defaultCatalogServerID {
            let remoteID = downloads ? defaultDownloadsLibraryID(for: server) : defaultLibraryID(for: server)
            if let remoteID {
                filter = .library(CatalogLibraryID(serverID: server, remoteID: remoteID))
            } else {
                filter = catalogProfiles.count == 1 ? .all : .server(server)
            }
        } else {
            filter = .all
        }
        return CatalogLibraryConfiguration(serverIDs: catalogServerIDs, initialFilter: filter)
    }

    var catalogLibraries: [CatalogLibrary] {
        _ = libraryCacheRevision
        let profiles = catalogProfiles
        return profiles.flatMap { profile in
            cachedLibraries(for: profile.id).filter { !$0.unavailable }.map {
                CatalogLibrary(library: $0, profile: profile, showServerNames: profiles.count > 1)
            }
        }
    }

    func refreshCatalogLibraries() async -> Set<ServerID> {
        let responses = await ServerCatalog.fetch(catalogClients) { try await $0.libraries() }
        guard !Task.isCancelled else { return [] }
        var refreshed: Set<ServerID> = []
        for response in responses where catalogServerIDs.contains(response.serverID.description) {
            if case .success(let libraries) = response.result {
                cacheLibraries(libraries, for: response.serverID)
                refreshed.insert(response.serverID)
            }
        }
        return refreshed
    }
}

enum CatalogFilterScreen: Hashable, Sendable {
    case library, downloads
}

enum CatalogSessionFilterPolicy {
    /// The filter a screen shows when it appears or its configuration
    /// changes: the filter chosen earlier this session while its server is
    /// still shown, else the default. A changed default replaces it.
    static func filter(
        remembered: CatalogLibraryFilter?,
        previous: CatalogLibraryConfiguration?,
        configuration: CatalogLibraryConfiguration
    ) -> CatalogLibraryFilter {
        if let previous, previous.initialFilter != configuration.initialFilter {
            return configuration.initialFilter
        }
        guard let remembered else { return configuration.initialFilter }
        if let server = remembered.serverID, !configuration.serverIDs.contains(server.description) {
            return configuration.initialFilter
        }
        return remembered
    }
}
