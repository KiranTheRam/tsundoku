import Foundation
import UIKit
import WidgetKit

actor PosterCache {
    private struct Flight<Value: Sendable> {
        let id = UUID()
        let task: Task<Value, Error>
    }

    private let memory = NSCache<NSString, NSData>()
    private let images = NSCache<NSString, UIImage>()
    private let directory: URL
    private var inFlight: [String: Flight<Data>] = [:]
    private var imageInFlight: [String: Flight<UIImage?>] = [:]
    private var replacements: [String: Flight<UIImage?>] = [:]
    private var widgetReloadTask: Task<Void, Never>?
    private var generation = 0

    init(directory: URL? = nil) {
        if let directory {
            self.directory = directory.appending(path: "PosterCache", directoryHint: .isDirectory)
        } else {
            self.directory = TsundokuSharedStore.coverDirectory
        }
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var cacheDirectory = self.directory
        try? cacheDirectory.setResourceValues(values)
        memory.countLimit = 240
        memory.totalCostLimit = 20 * 1_024 * 1_024
        images.countLimit = 120
        images.totalCostLimit = 80 * 1_024 * 1_024
    }

    func image(for series: Series, client: ServerClient?) async throws -> UIImage? {
        try await image(for: series.id) {
            guard let client else {
                throw ServerClientError.unsupported("This cover is not cached on this device.")
            }
            return try await client.posterData(for: series)
        }
    }

    /// A book's own cover. Its key cannot collide with a series cover, which
    /// widgets read by series ID.
    func image(for book: Book, client: ServerClient?) async throws -> UIImage? {
        try await image(for: Self.bookKey(book)) {
            guard let client else {
                throw ServerClientError.unsupported("This cover is not cached on this device.")
            }
            return try await client.bookPosterData(for: book)
        }
    }

    static func bookKey(_ book: Book) -> String { "book-" + book.id }

    /// Share both downloaded bytes and prepared thumbnails between visible
    /// cards, navigation destinations, and cells recreated while scrolling.
    func image(for key: String, load: @escaping @Sendable () async throws -> Data) async throws -> UIImage? {
        if let image = images.object(forKey: key as NSString) { return image }
        let requestGeneration = generation
        if let flight = imageInFlight[key] {
            let image = try await flight.task.value
            guard requestGeneration == generation else { throw CancellationError() }
            return image
        }
        let flight = Flight(task: Task { [self] in
            try Task.checkCancellation()
            let bytes = try await data(for: key, load: load)
            try Task.checkCancellation()
            return await Task.detached(priority: .userInitiated) {
                ImageProcessor.thumbnail(from: bytes, maxPixelSize: 640)
            }.value
        })
        imageInFlight[key] = flight
        defer {
            if imageInFlight[key]?.id == flight.id { imageInFlight[key] = nil }
        }
        let image = try await flight.task.value
        guard requestGeneration == generation else { throw CancellationError() }
        if let image, let bitmap = image.cgImage {
            images.setObject(image, forKey: key as NSString, cost: bitmap.bytesPerRow * bitmap.height)
        }
        return image
    }

    func data(for series: Series, client: ServerClient) async throws -> Data {
        try await data(for: series.id) { try await client.posterData(for: series) }
    }

    func data(for key: String, load: @escaping @Sendable () async throws -> Data) async throws -> Data {
        if let cached = memory.object(forKey: key as NSString) { return cached as Data }
        let fileURL = fileURL(for: key)
        if let data = try? Data(contentsOf: fileURL), !data.isEmpty {
            memory.setObject(data as NSData, forKey: key as NSString, cost: data.count)
            return data
        }
        let requestGeneration = generation
        if let flight = inFlight[key] {
            let data = try await flight.task.value
            guard requestGeneration == generation else { throw CancellationError() }
            return data
        }
        let flight = Flight(task: Task { try await load() })
        inFlight[key] = flight
        defer {
            // A cancelled request may finish after refresh has started its
            // replacement. It must not remove that replacement's shared task.
            if inFlight[key]?.id == flight.id { inFlight[key] = nil }
        }
        let data = try await flight.task.value
        guard requestGeneration == generation else { throw CancellationError() }
        memory.setObject(data as NSData, forKey: key as NSString, cost: data.count)
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        scheduleWidgetReload()
        return data
    }

    /// A pull refresh revalidates visible covers only. Keep serving the
    /// previous copy until the replacement is decoded and safely on disk.
    func revalidate(_ key: String, load: @escaping @Sendable () async throws -> Data) async throws -> UIImage? {
        if let flight = imageInFlight[key] { return try await flight.task.value }
        if let flight = replacements[key] { return try await flight.task.value }
        let requestedGeneration = generation
        let flight = Flight(task: Task { [self] () throws -> UIImage? in
            let bytes = try await load()
            try Task.checkCancellation()
            let image = await Task.detached(priority: .utility) {
                ImageProcessor.thumbnail(from: bytes, maxPixelSize: 640)
            }.value
            guard requestedGeneration == generation, let image, let bitmap = image.cgImage else { return nil }
            try bytes.write(to: fileURL(for: key), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            memory.setObject(bytes as NSData, forKey: key as NSString, cost: bytes.count)
            images.setObject(image, forKey: key as NSString, cost: bitmap.bytesPerRow * bitmap.height)
            scheduleWidgetReload()
            return image
        })
        replacements[key] = flight
        defer { if replacements[key]?.id == flight.id { replacements[key] = nil } }
        return try await flight.task.value
    }

    func removeAll() {
        generation &+= 1
        for flight in replacements.values { flight.task.cancel() }
        replacements.removeAll()
        for flight in inFlight.values { flight.task.cancel() }
        for flight in imageInFlight.values { flight.task.cancel() }
        inFlight.removeAll()
        imageInFlight.removeAll()
        widgetReloadTask?.cancel()
        widgetReloadTask = nil
        memory.removeAllObjects()
        images.removeAllObjects()
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func fileURL(for key: String) -> URL {
        let safeName = key.map { character in
            character.isLetter || character.isNumber || character == "-" ? character : "_"
        }
        return directory.appending(path: String(safeName) + ".img")
    }

    private func scheduleWidgetReload() {
        guard widgetReloadTask == nil else { return }
        widgetReloadTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            WidgetCenter.shared.reloadTimelines(ofKind: "com.kramji12.KomgaReader.continue-reading")
            await self?.finishWidgetReload()
        }
    }

    private func finishWidgetReload() { widgetReloadTask = nil }
}
