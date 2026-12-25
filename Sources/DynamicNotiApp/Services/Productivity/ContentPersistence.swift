import DynamicNotiCore
import Foundation

private enum AppSupportFolder {
    static let url = (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support"))
        .appendingPathComponent("Notch Space", isDirectory: true)
}

/// Reads and writes clipboard history on a background queue, in order.
final class ClipboardPersistence: Sendable {
    private static let directory = AppSupportFolder.url.appendingPathComponent("Clipboard", isDirectory: true)
    private let archive = ClipboardArchive(directory: directory)
    private let queue = DispatchQueue(label: "com.duyhung.notchspace.clipboard-archive", qos: .utility)

    func load() async -> [ClipboardEntry] {
        await withCheckedContinuation { continuation in
            queue.async { [archive] in continuation.resume(returning: archive.load()) }
        }
    }

    func save(_ entries: [ClipboardEntry]) {
        queue.async { [archive] in
            try? archive.save(entries)
            // Copied text can be sensitive: keep it out of Time Machine
            var folder = Self.directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? folder.setResourceValues(values)
        }
    }

    func deleteAll() {
        queue.async { [archive] in archive.deleteAll() }
    }

    func waitUntilSaved() {
        queue.sync {}
    }
}

final class ShelfPersistence: Sendable {
    private let archive = ShelfArchive(directory: AppSupportFolder.url)
    private let queue = DispatchQueue(label: "com.duyhung.notchspace.shelf-archive", qos: .utility)

    func load() async -> [ShelfItem] {
        await withCheckedContinuation { continuation in
            queue.async { [archive] in continuation.resume(returning: archive.load()) }
        }
    }

    func save(_ items: [ShelfItem]) {
        queue.async { [archive] in try? archive.save(items) }
    }

    func waitUntilSaved() {
        queue.sync {}
    }
}
