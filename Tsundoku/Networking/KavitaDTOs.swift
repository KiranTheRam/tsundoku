import Foundation

struct KavitaUserDTO: Decodable, Sendable {
    let id: Int
    let username: String?
    let email: String?
}

struct KavitaAuthKeyExpiryDTO: Decodable, Sendable {
    let expiresAt: Date?
}

struct KavitaLibraryDTO: Decodable, Sendable {
    let id: Int
    let name: String?
    let type: Int

    var domain: Library {
        Library(
            id: String(id),
            name: name ?? "Library \(id)",
            unavailable: false,
            contentType: type == KavitaLibraryType.manga.rawValue ? .manga : .other
        )
    }
}

struct KavitaSeriesDTO: Decodable, Sendable {
    let id: Int
    let name: String?
    let localizedName: String?
    let sortName: String?
    let pages: Int
    let pagesRead: Int
    let libraryId: Int
    let lastChapterAddedUtc: Date?
    let isHidden: Bool?
    /// The newest progress time on the server's own clock, without a zone
    /// (`KavitaServerClock`). Kept as text so an odd value cannot fail the
    /// whole series.
    let latestReadDate: String?

    func domain(
        serverID: ServerID,
        libraryType: Int?,
        metadata: KavitaSeriesMetadataDTO? = nil,
        detail: KavitaSeriesDetailDTO? = nil,
        serverUTCOffset: TimeInterval? = nil
    ) -> Series {
        let resolvedTitle = [localizedName, name, sortName]
            .compactMap { $0?.nilIfEmpty }
            .first ?? "Series \(id)"
        var seenTitles = Set([resolvedTitle])
        let alternateTitles = [localizedName, name, sortName]
            .compactMap { $0?.nilIfEmpty }
            .filter { seenTitles.insert($0).inserted }
        let visibleChapters = detail?.allChapterEntries.map(\.chapter)
        let totalCount = visibleChapters?.count ?? (pages > 0 ? 1 : 0)
        let readCount = visibleChapters?.filter {
            KavitaProgressPolicy.isComplete(rawPage: $0.pagesRead, pageCount: max(1, $0.pages))
        }.count ?? (pagesRead >= pages && pages > 0 ? totalCount : 0)
        let inProgress = visibleChapters?.filter {
            KavitaProgressPolicy.hasProgress(rawPage: $0.pagesRead)
                && !KavitaProgressPolicy.isComplete(rawPage: $0.pagesRead, pageCount: max(1, $0.pages))
        }.count ?? (pagesRead > 0 && pagesRead < pages ? 1 : 0)
        return Series(
            key: SeriesKey(serverID: serverID, remoteID: String(id)),
            libraryID: String(libraryId),
            title: resolvedTitle,
            catalogSortTitle: sortName?.nilIfEmpty,
            summary: metadata?.summary ?? "",
            status: metadata?.publicationStatus.title ?? "",
            readingDirection: libraryType == KavitaLibraryType.manga.rawValue ? "RIGHT_TO_LEFT" : "LEFT_TO_RIGHT",
            genres: metadata?.genres?.compactMap(\.title) ?? [],
            tags: metadata?.tags?.compactMap(\.title) ?? [],
            booksCount: totalCount,
            booksReadCount: readCount,
            booksInProgressCount: inProgress,
            lastModified: lastChapterAddedUtc,
            libraryContentType: libraryType == KavitaLibraryType.manga.rawValue ? .manga : .other,
            alternateTitles: alternateTitles,
            publicationYear: metadata?.releaseYear.flatMap { $0 > 0 ? $0 : nil },
            creators: metadata?.writers?.compactMap(\.name) ?? [],
            isHidden: isHidden ?? false,
            pageCount: pages,
            pagesRead: pagesRead,
            lastReadAt: latestReadDate.flatMap { KavitaServerClock.instant(serverLocal: $0, offset: serverUTCOffset) }
        )
    }
}

/// Kavita reports some times (such as a series' `LatestReadDate`) on the
/// server's local clock with no zone. The server's offset from UTC comes
/// from a chapter that carries both `lastReadingProgress` and
/// `lastReadingProgressUtc`, which Kavita writes at the same moment.
enum KavitaServerClock {
    /// Offsets are rounded to the quarter hour, the finest real time zone step.
    static let offsetStep: TimeInterval = 15 * 60

    /// The wall-clock reading of a Kavita date string, as if it were UTC,
    /// and whether the string named its own zone. Kavita's "never" value
    /// (year 1) gives nil.
    static func parse(_ value: String) -> (date: Date, hasZone: Bool)? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("0001-") else { return nil }
        if let date = APIWireDateParser.iso8601(trimmed) { return (date, true) }
        // "yyyy-MM-ddTHH:mm:ss" with an optional fraction of any length.
        let parts = trimmed.split(separator: ".", maxSplits: 1)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        guard let whole = formatter.date(from: String(parts[0])) else { return nil }
        var fraction: TimeInterval = 0
        if parts.count == 2 {
            let digits = parts[1].prefix { $0.isNumber }
            guard !digits.isEmpty, let parsed = Double("0." + digits) else { return nil }
            fraction = parsed
        }
        return (whole.addingTimeInterval(fraction), false)
    }

    /// The server's offset from UTC, from one moment on both clocks.
    static func offset(serverLocal: String, utc: String) -> TimeInterval? {
        guard let local = parse(serverLocal), !local.hasZone, let absolute = parse(utc) else { return nil }
        let raw = local.date.timeIntervalSince(absolute.date)
        let rounded = (raw / offsetStep).rounded() * offsetStep
        guard abs(rounded) <= 14 * 60 * 60, abs(raw - rounded) < 5 * 60 else { return nil }
        return rounded
    }

    /// The moment a server-local time names. A time without a zone needs
    /// the server's offset; without one it stays unknown.
    static func instant(serverLocal value: String, offset: TimeInterval?) -> Date? {
        guard let parsed = parse(value) else { return nil }
        if parsed.hasZone { return parsed.date }
        guard let offset else { return nil }
        return parsed.date.addingTimeInterval(-offset)
    }
}

struct KavitaSeriesMetadataDTO: Decodable, Sendable {
    struct NamedValue: Decodable, Sendable { let title: String? }
    struct Person: Decodable, Sendable { let name: String? }
    let summary: String?
    let genres: [NamedValue]?
    let tags: [NamedValue]?
    let publicationStatus: Int
    let releaseYear: Int?
    let writers: [Person]?
}

struct KavitaSeriesDetailDTO: Decodable, Sendable {
    let specials: [KavitaChapterDTO]?
    let chapters: [KavitaChapterDTO]?
    let volumes: [KavitaVolumeDTO]?
    let storylineChapters: [KavitaChapterDTO]?
    let unreadCount: Int
    let totalCount: Int

    private struct ArchiveKey: Hashable {
        let volumeID: Int
        let paths: [String]
    }

    struct ChapterEntry: Sendable {
        let chapter: KavitaChapterDTO
        let volumeTitle: String?
        let volumeNumber: Double?
        let displaysAsVolume: Bool

        init(chapter: KavitaChapterDTO, volumeTitle: String?, volumeNumber: Double?, displaysAsVolume: Bool = false) {
            self.chapter = chapter
            self.volumeTitle = volumeTitle
            self.volumeNumber = volumeNumber
            self.displaysAsVolume = displaysAsVolume
        }
    }

    var allChapterEntries: [ChapterEntry] {
        let volumeCandidates = (volumes ?? []).flatMap { volume in
            (volume.chapters ?? []).map {
                ChapterEntry(chapter: $0, volumeTitle: volume.name, volumeNumber: volume.number)
            }
        }
        let unscopedCandidates = ((chapters ?? []) + (storylineChapters ?? []) + (specials ?? []))
            .map { ChapterEntry(chapter: $0, volumeTitle: nil, volumeNumber: nil) }
        var seen = Set<Int>()
        let uniqueIDs = (volumeCandidates + unscopedCandidates)
            .filter { seen.insert($0.chapter.id).inserted }
        // Kavita can return the same archive twice under different chapter IDs:
        // once as a whole-volume sentinel and once as an ordinary chapter.
        // Collapse only those exact, same-volume file matches. Other chapters
        // may intentionally share a volume and must remain separate.
        var archiveGroups: [ArchiveKey: [ChapterEntry]] = [:]
        for entry in uniqueIDs {
            guard let paths = entry.chapter.archiveFileIdentity else { continue }
            archiveGroups[ArchiveKey(volumeID: entry.chapter.volumeId, paths: paths), default: []].append(entry)
        }
        var collapsed = Set<Int>()
        var entries: [ChapterEntry] = []
        for candidate in uniqueIDs {
            guard !collapsed.contains(candidate.chapter.id) else { continue }
            guard let paths = candidate.chapter.archiveFileIdentity,
                  let duplicates = archiveGroups[ArchiveKey(volumeID: candidate.chapter.volumeId, paths: paths)],
                  duplicates.count > 1,
                  let archive = duplicates.first(where: {
                      KavitaBookNaming.isVolumeArchive(chapterNumber: $0.chapter.range, minNumber: $0.chapter.minNumber)
                  }) else {
                entries.append(candidate)
                continue
            }
            duplicates.forEach { collapsed.insert($0.chapter.id) }
            let chosen = duplicates.reduce(archive, Self.preferredProgressEntry)
            entries.append(ChapterEntry(
                chapter: chosen.chapter,
                volumeTitle: archive.volumeTitle ?? chosen.volumeTitle,
                volumeNumber: archive.volumeNumber ?? chosen.volumeNumber,
                displaysAsVolume: true
            ))
        }
        return entries
            .sorted { lhs, rhs in
                let leftOrder = lhs.displaysAsVolume ? lhs.volumeNumber ?? lhs.chapter.sortOrder
                    : lhs.chapter.effectiveSortOrder(parentVolumeNumber: lhs.volumeNumber)
                let rightOrder = rhs.displaysAsVolume ? rhs.volumeNumber ?? rhs.chapter.sortOrder
                    : rhs.chapter.effectiveSortOrder(parentVolumeNumber: rhs.volumeNumber)
                if leftOrder == rightOrder { return lhs.chapter.id < rhs.chapter.id }
                return leftOrder < rightOrder
            }
    }

    private static func preferredProgressEntry(_ lhs: ChapterEntry, _ rhs: ChapterEntry) -> ChapterEntry {
        let leftHasProgress = lhs.chapter.pagesRead > 0
        let rightHasProgress = rhs.chapter.pagesRead > 0
        if leftHasProgress != rightHasProgress { return leftHasProgress ? lhs : rhs }
        if leftHasProgress {
            let leftDate = lhs.chapter.lastReadingProgressUtc ?? .distantPast
            let rightDate = rhs.chapter.lastReadingProgressUtc ?? .distantPast
            if leftDate != rightDate { return leftDate > rightDate ? lhs : rhs }
            if lhs.chapter.pagesRead != rhs.chapter.pagesRead {
                return lhs.chapter.pagesRead > rhs.chapter.pagesRead ? lhs : rhs
            }
        }
        let leftIsVolume = KavitaBookNaming.isVolumeArchive(chapterNumber: lhs.chapter.range, minNumber: lhs.chapter.minNumber)
        return leftIsVolume ? lhs : rhs
    }

    var allChapters: [KavitaChapterDTO] { allChapterEntries.map(\.chapter) }
}

struct KavitaVolumeDTO: Decodable, Sendable {
    let id: Int
    let seriesId: Int
    let name: String?
    let number: Double?
    let chapters: [KavitaChapterDTO]?
}

struct KavitaMangaFileDTO: Decodable, Sendable {
    let id: Int
    let pages: Int
    let bytes: Int64
    let format: Int
    let filePath: String?
    let `extension`: String?
    let koreaderHash: String?

    var displayName: String? {
        guard let filePath = filePath?.nilIfEmpty else { return nil }
        return URL(fileURLWithPath: filePath).lastPathComponent.nilIfEmpty
    }
}

struct KavitaChapterDTO: Decodable, Sendable {
    let id: Int
    let range: String?
    let minNumber: Double
    let sortOrder: Double
    let pages: Int
    let isSpecial: Bool
    let title: String?
    let titleName: String?
    let files: [KavitaMangaFileDTO]?
    let pagesRead: Int
    let lastReadingProgressUtc: Date?
    let volumeId: Int
    let lastModifiedUtc: Date?
    let volumeTitle: String?
    let format: Int

    /// File IDs can change when Kavita rescans an archive. The source path is
    /// the strongest identity available for duplicate rows in one volume.
    var archiveFileIdentity: [String]? {
        guard let files, !files.isEmpty else { return nil }
        let paths = files.compactMap { $0.filePath?.nilIfEmpty }
        guard paths.count == files.count else { return nil }
        return paths.sorted()
    }

    func domain(
        serverID: ServerID,
        seriesID: Int,
        libraryID: Int,
        libraryType: Int? = nil,
        sequence: ReaderSequence? = nil,
        parentVolumeTitle: String? = nil,
        parentVolumeNumber: Double? = nil,
        displaysAsVolume: Bool = false
    ) -> Book {
        let file = files?.first
        let resolvedFormat = file?.format ?? format
        let pageCount = max(1, max(pages, file?.pages ?? 0))
        let progressDate = lastReadingProgressUtc?.meaningfulKavitaProgressDate
        let hasProgress = KavitaProgressPolicy.hasProgress(rawPage: pagesRead)
        let normalizedPage = hasProgress ? KavitaProgressPolicy.normalizedPosition(rawPage: pagesRead, pageCount: pageCount) : nil
        let completed = KavitaProgressPolicy.isComplete(rawPage: pagesRead, pageCount: pageCount)
        let contentKind: BookContentKind = resolvedFormat == KavitaMangaFormat.epub.rawValue ? .epub : .images
        let revision = file?.koreaderHash?.nilIfEmpty
            ?? lastModifiedUtc?.ISO8601Format()
            ?? "kavita-\(id)-\(pageCount)"
        let label = KavitaBookNaming.resolve(
            chapterTitle: title,
            titleName: titleName,
            chapterNumber: range,
            minNumber: minNumber,
            sortOrder: sortOrder,
            volumeTitle: volumeTitle?.nilIfEmpty ?? parentVolumeTitle?.nilIfEmpty,
            volumeNumber: parentVolumeNumber.map(KavitaBookNaming.displayNumber),
            fileName: file?.displayName,
            fallbackID: String(id),
            forceVolume: displaysAsVolume
        )
        return Book(
            key: BookKey(serverID: serverID, remoteID: String(id)),
            seriesKey: SeriesKey(serverID: serverID, remoteID: String(seriesID)),
            title: label.title,
            number: label.number,
            numberSort: label.sortOrder,
            sizeBytes: file?.bytes ?? 0,
            fileHash: revision,
            mediaType: resolvedFormat.mediaType,
            pageCount: pageCount,
            readPage: normalizedPage,
            completed: completed,
            readProgressModifiedAt: hasProgress ? progressDate : nil,
            lastModified: lastModifiedUtc,
            contentKind: contentKind,
            remoteContext: RemoteBookContext(
                seriesID: String(seriesID),
                volumeID: String(volumeId),
                libraryID: String(libraryID),
                chapterID: String(id),
                sequence: sequence,
                readingDirection: libraryType == KavitaLibraryType.manga.rawValue ? "RIGHT_TO_LEFT" : "LEFT_TO_RIGHT"
            ),
            contentRevision: revision,
            trackerProgressUnit: label.trackerProgressUnit,
            trackerFileName: file?.displayName,
            trackerIsSpecial: isSpecial
        )
    }

    func effectiveSortOrder(parentVolumeNumber: Double?) -> Double {
        KavitaBookNaming.isVolumeArchive(chapterNumber: range, minNumber: minNumber)
            ? parentVolumeNumber ?? sortOrder
            : sortOrder
    }
}

struct KavitaBookLabel: Equatable, Sendable {
    let title: String
    let number: String
    let sortOrder: Double
    let trackerProgressUnit: TrackerProgressUnit

    init(
        title: String,
        number: String,
        sortOrder: Double,
        trackerProgressUnit: TrackerProgressUnit = .chapter
    ) {
        self.title = title
        self.number = number
        self.sortOrder = sortOrder
        self.trackerProgressUnit = trackerProgressUnit
    }
}

enum KavitaBookNaming {
    private static let volumeArchiveSentinel = -100_000.0

    static func isVolumeArchive(chapterNumber: String?, minNumber: Double?) -> Bool {
        if let chapterNumber = chapterNumber?.nilIfEmpty {
            return Double(chapterNumber) == volumeArchiveSentinel
        }
        return minNumber == volumeArchiveSentinel
    }

    static func resolve(
        chapterTitle: String?,
        titleName: String?,
        chapterNumber: String?,
        minNumber: Double?,
        sortOrder: Double,
        volumeTitle: String?,
        volumeNumber: String?,
        fileName: String?,
        fallbackID: String,
        forceVolume: Bool = false
    ) -> KavitaBookLabel {
        let normalizedVolumeNumber = meaningfulValue(volumeNumber)
        let normalizedVolumeTitle = meaningfulValue(volumeTitle)
        // Kavita also uses -100000 for standalone books. Those entries have no
        // real volume metadata, so they must retain their book/file title.
        let isVolume = (forceVolume || isVolumeArchive(chapterNumber: chapterNumber, minNumber: minNumber))
            && (normalizedVolumeNumber != nil || normalizedVolumeTitle != nil)
        if isVolume {
            let title = normalizedVolumeTitle
                ?? normalizedVolumeNumber.map { "Volume \($0)" }
                ?? fileTitle(fileName)
                ?? meaningfulValue(titleName)
                ?? meaningfulValue(chapterTitle)
                ?? "Volume"
            let number = normalizedVolumeNumber ?? normalizedVolumeTitle ?? fallbackID
            return KavitaBookLabel(
                title: title,
                number: number,
                sortOrder: normalizedVolumeNumber.flatMap(Double.init) ?? sortOrder,
                trackerProgressUnit: .volume
            )
        }

        let chapterLabel = meaningfulValue(chapterNumber)
        let minimumLabel = minNumber.flatMap { $0 == volumeArchiveSentinel ? nil : displayNumber($0) }
        let title = [
            meaningfulValue(titleName),
            meaningfulValue(chapterTitle),
            fileTitle(fileName),
            chapterLabel
        ].compactMap { $0 }.first ?? "Book \(fallbackID)"
        let hasSentinel = isVolumeArchive(chapterNumber: chapterNumber, minNumber: minNumber)
            || minNumber == volumeArchiveSentinel
        let number = chapterLabel ?? minimumLabel ?? (hasSentinel ? title : fallbackID)
        return KavitaBookLabel(title: title, number: number, sortOrder: sortOrder)
    }

    static func displayNumber(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(value)
    }

    private static func meaningfulValue(_ value: String?) -> String? {
        guard let value = value?.nilIfEmpty else { return nil }
        if Double(value) == volumeArchiveSentinel { return nil }
        let compact = value.lowercased().filter { !$0.isWhitespace }
        let synthetic = [
            "chapter-100000", "chapter-100000.0",
            "book-100000", "book-100000.0",
            "volume-100000", "volume-100000.0"
        ]
        return synthetic.contains(compact) ? nil : value
    }

    private static func fileTitle(_ value: String?) -> String? {
        guard let value = value?.nilIfEmpty else { return nil }
        let name = URL(fileURLWithPath: value).lastPathComponent
        return URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent.nilIfEmpty
    }

}

struct KavitaChapterInfoDTO: Decodable, Sendable {
    let chapterNumber: String?
    let volumeNumber: String?
    let volumeId: Int
    let seriesName: String?
    let seriesFormat: Int
    let seriesId: Int
    let libraryId: Int
    let libraryType: Int
    let chapterTitle: String?
    let pages: Int
    let fileName: String?
    let pageDimensions: [KavitaFileDimensionDTO]?
}

struct KavitaFileDimensionDTO: Decodable, Sendable {
    let width: Int
    let height: Int
    let pageNumber: Int
    let fileName: String?
}

struct KavitaProgressDTO: Codable, Sendable {
    let volumeId: Int
    let chapterId: Int
    let pageNum: Int
    let seriesId: Int
    let libraryId: Int
    let bookScrollId: String?
    let lastModifiedUtc: Date?

    init(
        volumeId: Int,
        chapterId: Int,
        pageNum: Int,
        seriesId: Int,
        libraryId: Int,
        bookScrollId: String?,
        lastModifiedUtc: Date? = nil
    ) {
        self.volumeId = volumeId
        self.chapterId = chapterId
        self.pageNum = pageNum
        self.seriesId = seriesId
        self.libraryId = libraryId
        self.bookScrollId = bookScrollId
        self.lastModifiedUtc = lastModifiedUtc
    }
}

struct KavitaBookInfoDTO: Decodable, Sendable {
    let bookTitle: String?
    let seriesId: Int
    let volumeId: Int
    let seriesFormat: Int
    let seriesName: String?
    let chapterNumber: String?
    let volumeNumber: String?
    let libraryId: Int
    let pages: Int
    let chapterTitle: String?
}

struct EPUBTableOfContentsItem: Codable, Hashable, Sendable, Identifiable {
    let title: String
    let part: String?
    let page: Int
    let children: [EPUBTableOfContentsItem]

    var id: String { "\(page):\(part ?? ""):\(title)" }

    private enum CodingKeys: String, CodingKey { case title, part, page, children }

    init(title: String, part: String?, page: Int, children: [EPUBTableOfContentsItem] = []) {
        self.title = title
        self.part = part
        self.page = page
        self.children = children
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? "Section"
        part = try values.decodeIfPresent(String.self, forKey: .part)
        page = try values.decodeIfPresent(Int.self, forKey: .page) ?? 0
        children = try values.decodeIfPresent([EPUBTableOfContentsItem].self, forKey: .children) ?? []
    }
}

struct KavitaCollectionDTO: Decodable, Sendable {
    let id: Int
    let title: String?
    let itemCount: Int
}

struct KavitaReadingListDTO: Decodable, Sendable {
    let id: Int
    let title: String?
    let summary: String?
    let itemCount: Int
}

struct KavitaReadingListItemDTO: Decodable, Sendable {
    struct Chapter: Decodable, Sendable {
        let id: Int
        let range: String?
        let titleName: String?
        let minNumber: Double
        let sortOrder: Double
        let pages: Int
        let isSpecial: Bool
    }

    struct Volume: Decodable, Sendable {
        let id: Int
        let seriesId: Int
        let name: String?
        let number: Double?
    }

    let order: Int
    let chapterId: Int
    let seriesId: Int
    let seriesName: String?
    let seriesFormat: Int
    let pagesRead: Int
    let volumeId: Int
    let libraryId: Int
    let title: String?
    let lastReadingProgressUtc: Date?
    let chapter: Chapter?
    let volume: Volume?

    func domain(serverID: ServerID, readingListID: String, libraryType: Int?) -> Book {
        let chapter = chapter
        let pageCount = max(1, chapter?.pages ?? 1)
        let progressDate = lastReadingProgressUtc?.meaningfulKavitaProgressDate
        let hasProgress = KavitaProgressPolicy.hasProgress(rawPage: pagesRead)
        let contentKind: BookContentKind = seriesFormat == KavitaMangaFormat.epub.rawValue ? .epub : .images
        let label = KavitaBookNaming.resolve(
            chapterTitle: title,
            titleName: chapter?.titleName,
            chapterNumber: chapter?.range,
            minNumber: chapter?.minNumber,
            sortOrder: chapter?.sortOrder ?? Double(order),
            volumeTitle: volume?.name,
            volumeNumber: volume?.number.map(KavitaBookNaming.displayNumber),
            fileName: nil,
            fallbackID: chapter == nil ? String(order + 1) : String(chapterId)
        )
        return Book(
            key: BookKey(serverID: serverID, remoteID: String(chapterId)),
            seriesKey: SeriesKey(serverID: serverID, remoteID: String(seriesId)),
            title: label.title,
            number: label.number,
            numberSort: label.sortOrder,
            sizeBytes: 0,
            fileHash: "kavita-\(chapterId)-\(pageCount)",
            mediaType: seriesFormat.mediaType,
            pageCount: pageCount,
            readPage: hasProgress ? KavitaProgressPolicy.normalizedPosition(rawPage: pagesRead, pageCount: pageCount) : nil,
            completed: KavitaProgressPolicy.isComplete(rawPage: pagesRead, pageCount: pageCount),
            readProgressModifiedAt: hasProgress ? progressDate : nil,
            lastModified: nil,
            contentKind: contentKind,
            remoteContext: RemoteBookContext(
                seriesID: String(seriesId),
                volumeID: String(volumeId),
                libraryID: String(libraryId),
                chapterID: String(chapterId),
                sequence: .readingList(readingListID: readingListID),
                readingDirection: libraryType == KavitaLibraryType.manga.rawValue ? "RIGHT_TO_LEFT" : "LEFT_TO_RIGHT"
            ),
            trackerProgressUnit: label.trackerProgressUnit
        )
    }
}

struct KavitaSearchGroupDTO: Decodable, Sendable {
    struct Result: Decodable, Sendable { let seriesId: Int }
    /// A person whose name or alias matches (Kavita leaves `roles` empty).
    struct Person: Decodable, Sendable {
        let id: Int
        let name: String
        let aliases: [String]

        private enum CodingKeys: String, CodingKey { case id, name, aliases }

        init(id: Int, name: String, aliases: [String] = []) {
            self.id = id
            self.name = name
            self.aliases = aliases
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(Int.self, forKey: .id)
            name = try container.decode(String.self, forKey: .name)
            aliases = ((try? container.decodeIfPresent([Alias].self, forKey: .aliases)) ?? []).compactMap(\.alias)
        }

        private struct Alias: Decodable {
            let alias: String?
            init(from decoder: Decoder) throws {
                if let value = try? decoder.singleValueContainer().decode(String.self) {
                    alias = value
                } else {
                    alias = try? decoder.container(keyedBy: AliasKey.self).decodeIfPresent(String.self, forKey: .alias)
                }
            }
            private enum AliasKey: String, CodingKey { case alias }
        }
    }

    let series: [Result]?
    let persons: [Person]

    private enum CodingKeys: String, CodingKey { case series, persons }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        series = try container.decodeIfPresent([Result].self, forKey: .series)
        // People only add results; a shape this build does not expect must
        // not break the title search.
        persons = ((try? container.decodeIfPresent([LossyPerson].self, forKey: .persons)) ?? []).compactMap(\.value)
    }

    private struct LossyPerson: Decodable {
        let value: Person?
        init(from decoder: Decoder) throws { value = try? Person(from: decoder) }
    }
}

struct KavitaGroupedSeriesDTO: Decodable, Sendable {
    let seriesId: Int
}

struct KavitaPagination: Decodable, Sendable {
    let currentPage: Int
    let totalPages: Int
    let totalItems: Int
    let itemsPerPage: Int
}

enum KavitaLibraryType: Int, Sendable { case manga = 0 }
enum KavitaMangaFormat: Int, Sendable { case image = 0, archive = 1, unknown = 2, epub = 3, pdf = 4 }

enum KavitaProgressPolicy {
    /// Kavita keeps an AppUserProgress row when Mark Unread sets PagesRead to
    /// zero. Its modification timestamp therefore cannot distinguish unread
    /// from started; only a positive raw page represents resumable progress.
    static func hasProgress(rawPage: Int) -> Bool {
        rawPage > 0
    }

    static func normalizedPosition(rawPage: Int, pageCount: Int) -> Int {
        guard pageCount > 0 else { return 1 }
        return min(pageCount, max(0, rawPage) + 1)
    }

    static func rawPage(position: Int, pageCount: Int, completed: Bool) -> Int {
        completed ? max(0, pageCount) : max(0, min(pageCount - 1, position - 1))
    }

    static func isComplete(rawPage: Int, pageCount: Int) -> Bool {
        pageCount > 0 && rawPage >= pageCount
    }
}

enum KavitaEPUBProgressPolicy {
    // Kavita ignores a brand-new raw-page-zero write and Mark Unread can retain
    // the previous BookScrollId. Store Tsundoku's first section at raw page one
    // with a valid, inert XPath predicate so it remains distinguishable from
    // both the real second section and a later unread reset to raw page zero.
    private static let firstSectionMarker = "[boolean('tsundoku-first-section')]"

    static func retainsLocalLocator(_ saved: ReadingCheckpoint, for book: Book, over remote: RemoteProgress) -> Bool {
        // A raw page zero write may succeed without creating a server row.
        // An unread reset with a newer timestamp must still clear the locator.
        guard book.contentKind == .epub, book.pageCount == 1,
              remote.position == nil, !remote.completed, saved.pageCount == 1,
              !saved.completed, let locator = saved.epubLocator?.nilIfEmpty else { return false }
        let acknowledgedAt = remote.unreadEPUBLocator == locator ? saved.providerAcknowledgedAt : nil
        return (remote.modifiedAt ?? .distantPast) <= max(saved.observedAt, acknowledgedAt ?? .distantPast)
    }

    static func storedProgress(
        position: Int,
        pageCount: Int,
        completed: Bool,
        locator: String?
    ) -> (rawPage: Int, locator: String?) {
        let locator = unmarked(locator)
        // Raw page one is already completion for a one-section EPUB. Leave
        // that book unread until the reader explicitly finishes it.
        guard !completed, pageCount > 1, position == 1, let locator else {
            return (
                KavitaProgressPolicy.rawPage(
                    position: position,
                    pageCount: pageCount,
                    completed: completed
                ),
                locator
            )
        }
        return (1, locator + firstSectionMarker)
    }

    static func resumeProgress(
        rawPage: Int,
        pageCount: Int,
        locator: String?
    ) -> (position: Int?, locator: String?) {
        guard KavitaProgressPolicy.hasProgress(rawPage: rawPage) else {
            return (nil, nil)
        }
        let isFirstSection = rawPage == 1 && locator?.hasSuffix(firstSectionMarker) == true
        return (
            isFirstSection
                ? 1
                : KavitaProgressPolicy.normalizedPosition(rawPage: rawPage, pageCount: pageCount),
            unmarked(locator)
        )
    }

    private static func unmarked(_ locator: String?) -> String? {
        guard let locator = locator?.nilIfEmpty else { return nil }
        guard locator.hasSuffix(firstSectionMarker) else { return locator }
        return String(locator.dropLast(firstSectionMarker.count)).nilIfEmpty
    }
}

extension Int {
    var mediaType: String {
        switch KavitaMangaFormat(rawValue: self) {
        case .epub: "application/epub+zip"
        case .pdf: "application/pdf"
        case .archive: "application/x-comic-book"
        case .image: "image/*"
        case .unknown, .none: "application/octet-stream"
        }
    }
}

private extension Int {
    var title: String {
        switch self {
        case 0: "Ongoing"
        case 1: "Hiatus"
        case 2: "Completed"
        case 3: "Cancelled"
        case 4: "Ended"
        default: ""
        }
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

extension Date {
    var meaningfulKavitaProgressDate: Date? {
        self > Date(timeIntervalSince1970: 0) ? self : nil
    }
}

extension JSONDecoder {
    static var kavita: JSONDecoder {
        let decoder = JSONDecoder()
        // Kavita also emits UTC dates without a zone. Keep the same fallback
        // formats, but build them once per decoder instead of once per field.
        let utcFormatters = ["yyyy-MM-dd'T'HH:mm:ss.SSSSSSS", "yyyy-MM-dd'T'HH:mm:ss"].map { format in
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = format
            return formatter
        }
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            if let date = APIWireDateParser.iso8601(value) { return date }
            for formatter in utcFormatters {
                if let date = formatter.date(from: value) { return date }
            }
            throw DecodingError.dataCorruptedError(
                in: try decoder.singleValueContainer(),
                debugDescription: "Invalid Kavita date"
            )
        }
        return decoder
    }
}

extension JSONEncoder {
    static var kavita: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

enum APIWireDateParser {
    private static let precise = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let basic = Date.ISO8601FormatStyle()

    static func iso8601(_ value: String) -> Date? {
        (try? precise.parse(value)) ?? (try? basic.parse(value))
    }
}
