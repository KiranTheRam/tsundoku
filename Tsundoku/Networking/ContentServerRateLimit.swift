import Foundation

struct ContentServerRateLimitError: LocalizedError, Equatable, Sendable {
    let providerName: String
    let retryAt: Date

    init(providerName: String, response: HTTPURLResponse, now: Date = .now) {
        self.providerName = providerName
        retryAt = Self.retryDate(header: response.value(forHTTPHeaderField: "Retry-After"), now: now)
    }

    var errorDescription: String? {
        "\(providerName) is rate limited. Updates will resume after \(retryAt.formatted(date: .omitted, time: .shortened))."
    }

    static func retryDate(header: String?, now: Date) -> Date {
        if let header {
            if let seconds = Double(header), seconds.isFinite, seconds >= 0, seconds <= 31_536_000 {
                return now.addingTimeInterval(max(1, seconds))
            }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss z"
            if let date = formatter.date(from: header), date > now { return date }
        }
        return now.addingTimeInterval(60)
    }
}
