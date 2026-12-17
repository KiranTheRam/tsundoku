import Foundation

/// A section of Home. The raw values are stored, so never rename them.
enum HomeSection: String, CaseIterable, Codable, Identifiable, Sendable {
    case pinned
    case continueReading
    case readingStats
    case readingCalendar
    case readingActivity
    case downloads
    case wantToRead
    case recentlyUpdated
    case recentHistory

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pinned: "Pinned"
        case .continueReading: "Continue Reading"
        case .readingStats: "Reading Stats"
        case .readingCalendar: "Reading Calendar"
        case .readingActivity: "Activity"
        case .downloads: "Downloads"
        case .wantToRead: "Want to Read"
        case .recentlyUpdated: "Recently Updated"
        case .recentHistory: "Recent History"
        }
    }

    var symbol: String {
        switch self {
        case .pinned: "pin.fill"
        case .continueReading: "play.circle.fill"
        case .readingStats: "chart.bar.fill"
        case .readingCalendar: "calendar"
        case .readingActivity: "square.grid.3x3.fill"
        case .downloads: "arrow.down.circle.fill"
        case .wantToRead: "star.fill"
        case .recentlyUpdated: "sparkles"
        case .recentHistory: "clock.arrow.circlepath"
        }
    }

    /// One line in the Home editor saying what the section shows.
    var summary: String {
        switch self {
        case .pinned: "Series you pinned"
        case .continueReading: "Books in progress"
        case .readingStats: "Today, your streak and this week"
        case .readingCalendar: "This month's reading, day by day"
        case .readingActivity: "Your recent weeks of reading"
        case .downloads: "Series on this device"
        case .wantToRead: "Your Kavita Want to Read list"
        case .recentlyUpdated: "New in your default libraries"
        case .recentHistory: "The last books you opened here"
        }
    }

    /// The reading statistics cards, which always have something to show.
    var isReadingStatistics: Bool { [.readingStats, .readingCalendar, .readingActivity].contains(self) }

    /// Sections Home starts without; they are added in the Home editor.
    static let hiddenByDefault: Set<HomeSection> = [.readingCalendar, .readingActivity]
}

/// Which Home sections show, and in what order. Stored on this device
/// (`storageKey`) and shared between devices while Settings > iCloud Sync >
/// Home Layout is on (`HomeLayoutSyncPolicy`).
struct HomeLayoutConfiguration: Codable, Equatable, Sendable {
    static let storageKey = "home.layout.v1"

    /// Every section, each once, in display order (hidden ones included, so
    /// showing one again puts it back where it was).
    private(set) var order: [HomeSection]
    private(set) var hidden: Set<HomeSection>

    static let `default` = HomeLayoutConfiguration(order: HomeSection.allCases, hidden: HomeSection.hiddenByDefault)

    init(order: [HomeSection], hidden: Set<HomeSection>) {
        self.order = order
        self.hidden = hidden
        normalize()
    }

    var visibleSections: [HomeSection] { order.filter { !hidden.contains($0) } }

    var isDefault: Bool { self == .default }

    func isVisible(_ section: HomeSection) -> Bool { !hidden.contains(section) }

    mutating func setVisible(_ visible: Bool, _ section: HomeSection) {
        if visible { hidden.remove(section) } else { hidden.insert(section) }
    }

    /// Moves `section` to `index` in `order`, clamped to the list.
    mutating func move(_ section: HomeSection, to index: Int) {
        guard let current = order.firstIndex(of: section) else { return }
        let target = min(max(index, 0), order.count - 1)
        guard target != current else { return }
        order.remove(at: current)
        order.insert(section, at: target)
    }

    // MARK: Storage

    /// The stored form: section raw values, so a section added in a later
    /// build or removed from it never breaks decoding.
    private struct Stored: Codable {
        var order: [String]
        var hidden: [String]
    }

    init(from decoder: Decoder) throws {
        let stored = try Stored(from: decoder)
        self.init(
            order: stored.order.compactMap(HomeSection.init(rawValue:)),
            hidden: Set(stored.hidden.compactMap(HomeSection.init(rawValue:)))
        )
        // Sections the stored layout predates go to their default place,
        // switched off if Home starts without them.
        let known = Set(stored.order)
        for section in HomeSection.allCases where !known.contains(section.rawValue) {
            insertAtDefaultPosition(section)
            if HomeSection.hiddenByDefault.contains(section) { hidden.insert(section) }
        }
    }

    func encode(to encoder: Encoder) throws {
        try Stored(order: order.map(\.rawValue), hidden: hidden.map(\.rawValue).sorted()).encode(to: encoder)
    }

    /// The `@AppStorage` string; an empty or unreadable value is the default.
    init(storage: String) {
        guard let data = storage.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(Self.self, from: data)
        else {
            self = .default
            return
        }
        self = decoded
    }

    var storage: String {
        // AppStorage compares the serialized value to detect actual edits.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard !isDefault, let data = try? encoder.encode(self) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Normalizing

    /// Drops duplicates and appends any missing section, so `order` always
    /// lists every section exactly once.
    private mutating func normalize() {
        var seen = Set<HomeSection>()
        order = order.filter { seen.insert($0).inserted }
        for section in HomeSection.allCases where !seen.contains(section) {
            order.append(section)
        }
    }

    /// Puts `section` after the nearest section that precedes it by default.
    private mutating func insertAtDefaultPosition(_ section: HomeSection) {
        order.removeAll { $0 == section }
        let defaults = HomeSection.allCases
        guard let defaultIndex = defaults.firstIndex(of: section) else { return }
        for previous in defaults[..<defaultIndex].reversed() {
            if let index = order.firstIndex(of: previous) {
                order.insert(section, at: index + 1)
                return
            }
        }
        order.insert(section, at: 0)
    }
}

/// Drag reordering in the Home editor: which slot a dragged row is over.
enum HomeLayoutDragPolicy {
    /// The slot whose centre is nearest the dragged row's top edge at
    /// `offset` (from the list's top), clamped to the list.
    static func targetIndex(offset: CGFloat, slotHeight: CGFloat, count: Int) -> Int {
        guard count > 0, slotHeight > 0 else { return 0 }
        let index = Int((offset / slotHeight).rounded())
        return min(max(index, 0), count - 1)
    }
}
