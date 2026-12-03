import Foundation
import SwiftData

struct SeriesLaunchRequest: Hashable {
    let id = UUID()
    let series: Series
    let preferredBookID: String?
    let resumesReading: Bool
}

enum SystemNavigationConnectionPolicy {
    static func requiresActivation(
        connectedServerID: ServerID?,
        requestedServerID: ServerID
    ) -> Bool {
        connectedServerID != requestedServerID
    }
}

extension AppState {
    func resolveSeriesLaunch(_ request: SystemNavigationRequest) async throws -> SeriesLaunchRequest {
        guard request.kind == .series,
              let serverValue = request.serverID,
              let requestedServerID = ServerID(string: serverValue),
              let seriesID = request.seriesID else {
            throw ServerClientError.unsupported("Tsundoku couldn't identify that series.")
        }
        guard !retiredServerIDs.contains(requestedServerID.description) else {
            throw ServerClientError.unsupported("That series belongs to a server Tsundoku no longer supports.")
        }
        let matchingCachedSeries = try? modelContainer.mainContext.fetch(
            FetchDescriptor<CachedSeriesRecord>(predicate: #Predicate { $0.remoteID == seriesID })
        )
        let configuredServerIDs = Set(profiles.map(\.id))
        let configuredCachedSeries = matchingCachedSeries?.filter { record in
            guard let serverID = ServerID(string: record.serverID) else { return false }
            return configuredServerIDs.contains(serverID)
        } ?? []
        let cachedServerIDs = Set(configuredCachedSeries.compactMap { ServerID(string: $0.serverID) })
        let uniquelyCachedServerID = cachedServerIDs.count == 1 ? cachedServerIDs.first : nil
        let serverID = profiles.contains(where: { $0.id == requestedServerID })
            ? requestedServerID
            : uniquelyCachedServerID ?? (profiles.count == 1 ? profiles[0].id : nil)

        guard let serverID else {
            throw ServerClientError.unsupported("The server for this series is not configured on this device yet.")
        }
        guard let profile = profiles.first(where: { $0.id == serverID }) else {
            throw ServerClientError.unsupported("The server for this series is not configured on this device yet.")
        }
        let client: ServerClient?
        if SystemNavigationConnectionPolicy.requiresActivation(
            connectedServerID: activeClient?.profile.id,
            requestedServerID: serverID
        ) {
            client = await ensureActiveClient(for: profile)
        } else {
            client = activeClient
        }
        guard let client, client.profile.id == serverID else {
            throw ServerClientError.unsupported("Tsundoku couldn't connect to the server for this series.")
        }
        let cachedID = SeriesKey(serverID: serverID, remoteID: seriesID).id
        let descriptor = FetchDescriptor<CachedSeriesRecord>(predicate: #Predicate { $0.id == cachedID })
        let cached = (try? modelContainer.mainContext.fetch(descriptor).first)
            .flatMap { try? JSONDecoder().decode(Series.self, from: $0.payload) }
        let series: Series
        if let cached {
            series = cached
        } else {
            series = try await client.series(id: seriesID)
            cacheSeriesForSystemIntegration([series])
        }
        let mirroredBook = recentBookActivities.first {
            $0.serverID == serverID.description &&
                $0.seriesID == seriesID &&
                ($0.pageCount <= 0 || $0.page < $0.pageCount)
        }?.bookID
        return SeriesLaunchRequest(
            series: series,
            preferredBookID: request.bookID ?? mirroredBook,
            resumesReading: true
        )
    }
}
