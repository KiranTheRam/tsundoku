import Foundation
import Observation

/// A one-second sample of received payload bytes, including all concurrent
/// page, section and resource transfers belonging to each book.
struct DownloadSpeedSnapshot: Equatable {
    let megabitsPerSecondByBook: [String: Double]

    static let empty = DownloadSpeedSnapshot(megabitsPerSecondByBook: [:])

    init(megabitsPerSecondByBook: [String: Double]) {
        self.megabitsPerSecondByBook = megabitsPerSecondByBook
    }

    init(receivedBytes: [String: Int64], elapsed: TimeInterval, downloadingIDs: Set<String>) {
        guard elapsed.isFinite, elapsed > 0 else {
            megabitsPerSecondByBook = [:]
            return
        }
        megabitsPerSecondByBook = receivedBytes.reduce(into: [:]) { result, entry in
            guard downloadingIDs.contains(entry.key), entry.value > 0 else { return }
            // Mbps uses decimal megabits, not megabytes or mebibits.
            result[entry.key] = Double(entry.value) * 8 / 1_000_000 / elapsed
        }
    }

    var totalMegabitsPerSecond: Double { megabitsPerSecondByBook.values.reduce(0, +) }

    func megabitsPerSecond(for id: String) -> Double { megabitsPerSecondByBook[id] ?? 0 }

    static func formatted(_ value: Double) -> String {
        let safeValue = value.isFinite ? max(0, value) : 0
        return safeValue.formatted(.number.precision(.fractionLength(1))) + " Mbps"
    }
}

@MainActor @Observable
final class DownloadTransferSpeeds {
    private(set) var snapshot = DownloadSpeedSnapshot.empty

    func update(receivedBytes: [String: Int64], elapsed: TimeInterval, downloadingIDs: Set<String>) {
        snapshot = DownloadSpeedSnapshot(receivedBytes: receivedBytes, elapsed: elapsed, downloadingIDs: downloadingIDs)
    }

    func reset() { snapshot = .empty }
}
