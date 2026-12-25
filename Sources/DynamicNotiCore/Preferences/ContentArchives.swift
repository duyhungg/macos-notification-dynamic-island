import Foundation

/// Saves clipboard history between launches. Everything stays in one private folder on this Mac:
/// `history.json` plus one file per copied image.
public struct ClipboardArchive: Sendable {
    private struct Record: Codable {
        enum Kind: String, Codable { case text, url, color, image }
        var id: UUID
        var kind: Kind
        var text: String?
        var color: IslandColor?
        var pixelWidth: Int?
        var pixelHeight: Int?
        var thumbnail: Data?
        var previewText: String
        var dedupKey: String
        var isPinned: Bool
        var copiedAt: Date
    }

    private let directory: URL
    private var indexURL: URL { directory.appendingPathComponent("history.json") }

    public init(directory: URL) {
        self.directory = directory
    }

    public func load() -> [ClipboardEntry] {
        guard let data = try? Data(contentsOf: indexURL),
              let records = try? JSONDecoder().decode([Record].self, from: data) else { return [] }
        return records.compactMap { record in
            let kind: ClipboardContentKind
            switch record.kind {
            case .text:
                guard let text = record.text else { return nil }
                kind = .text(text)
            case .url:
                guard let text = record.text else { return nil }
                kind = .url(text)
            case .color:
                guard let text = record.text, let color = record.color else { return nil }
                kind = .colorHex(text, color)
            case .image:
                guard let image = try? Data(contentsOf: imageURL(record.id)) else { return nil }
                kind = .image(image, pixelWidth: record.pixelWidth ?? 1, pixelHeight: record.pixelHeight ?? 1)
            }
            return ClipboardEntry(
                id: record.id,
                kind: kind,
                previewText: record.previewText,
                dedupKey: record.dedupKey,
                isPinned: record.isPinned,
                copiedAt: record.copiedAt,
                thumbnail: record.thumbnail
            )
        }
    }

    public func save(_ entries: [ClipboardEntry]) throws {
        try PrivateStorage.prepare(directory)
        var liveImages: Set<String> = []
        var records: [Record] = []
        for entry in entries {
            var record = Record(
                id: entry.id, kind: .text, thumbnail: entry.thumbnail, previewText: entry.previewText,
                dedupKey: entry.dedupKey, isPinned: entry.isPinned, copiedAt: entry.copiedAt
            )
            switch entry.kind {
            case .text(let text):
                record.text = text
            case .url(let text):
                record.kind = .url
                record.text = text
            case .colorHex(let text, let color):
                record.kind = .color
                record.text = text
                record.color = color
            case .image(let data, let width, let height):
                record.kind = .image
                record.pixelWidth = width
                record.pixelHeight = height
                let url = imageURL(entry.id)
                if !FileManager.default.fileExists(atPath: url.path) {
                    try PrivateStorage.write(data, to: url)
                }
                liveImages.insert(url.lastPathComponent)
            }
            records.append(record)
        }
        try PrivateStorage.write(JSONEncoder().encode(records), to: indexURL)
        for name in try FileManager.default.contentsOfDirectory(atPath: directory.path)
        where name.hasSuffix(".image") && !liveImages.contains(name) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    public func deleteAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func imageURL(_ id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString).image")
    }
}

/// Remembers which files are on the shelf. Bookmarks keep working after a file is renamed or moved.
public struct ShelfArchive: Sendable {
    private struct Record: Codable {
        var bookmark: Data
        var addedAt: Date
    }

    private let fileURL: URL

    public init(directory: URL) {
        self.fileURL = directory.appendingPathComponent("shelf.json")
    }

    /// Files that no longer exist are left out.
    public func load() -> [ShelfItem] {
        guard let data = try? Data(contentsOf: fileURL),
              let records = try? JSONDecoder().decode([Record].self, from: data) else { return [] }
        return records.compactMap { record in
            var isStale = false
            guard let url = try? URL(
                resolvingBookmarkData: record.bookmark,
                options: [.withoutUI, .withoutMounting],
                bookmarkDataIsStale: &isStale
            ), let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
            let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            return ShelfItem(url: url, fileSize: size, addedAt: record.addedAt)
        }
    }

    public func save(_ items: [ShelfItem]) throws {
        try PrivateStorage.prepare(fileURL.deletingLastPathComponent())
        let records = items.compactMap { item in
            (try? item.url.bookmarkData()).map { Record(bookmark: $0, addedAt: item.addedAt) }
        }
        try PrivateStorage.write(JSONEncoder().encode(records), to: fileURL)
    }
}

/// Files only the current user can read.
enum PrivateStorage {
    static func prepare(_ directory: URL) throws {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    static func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
