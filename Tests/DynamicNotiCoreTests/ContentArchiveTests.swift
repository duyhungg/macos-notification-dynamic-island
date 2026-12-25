import Foundation
import Testing
@testable import DynamicNotiCore

@Suite("Content Archive Tests")
struct ContentArchiveTests {
    private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try body(directory)
    }

    private func image(_ bytes: Int, key: String, at time: TimeInterval) -> ClipboardEntry {
        ClipboardEntry(
            kind: .image(Data(repeating: 7, count: bytes), pixelWidth: 20, pixelHeight: 10),
            previewText: key, dedupKey: key, copiedAt: Date(timeIntervalSince1970: time), thumbnail: Data([1, 2])
        )
    }

    @Test("Clipboard history survives a round trip, privately, and cleans up removed images")
    func clipboardRoundTrip() throws {
        try withTemporaryDirectory { root in
            let folder = root.appendingPathComponent("Clipboard")
            let archive = ClipboardArchive(directory: folder)
            #expect(archive.load().isEmpty)

            var store = ClipboardHistoryStore()
            for text in ["xin chào", "https://apple.com", "#34C759"] {
                store.record(try #require(ClipboardHistoryStore.classifyText(text)))
            }
            let picture = image(500, key: "img", at: 1)
            store.record(picture)
            store.togglePin(id: picture.id)
            try archive.save(store.entries)
            #expect(archive.load() == store.entries)

            func mode(_ url: URL) throws -> Int? {
                try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
            }
            #expect(try mode(folder) == 0o700)
            for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
                #expect(try mode(folder.appendingPathComponent(name)) == 0o600)
            }

            store.clearAll()
            try archive.save(store.entries)
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["history.json"])
            archive.deleteAll()
            #expect(!FileManager.default.fileExists(atPath: folder.path))
        }
    }

    @Test("Restoring keeps newer copies and the size limits")
    func restoreAndLimits() {
        var store = ClipboardHistoryStore(maxUnpinnedItems: 3, maxUnpinnedImageBytes: 100)
        let fresh = image(80, key: "a", at: 50)
        store.record(fresh)
        store.restore([image(10, key: "a", at: 1), image(60, key: "b", at: 40), image(15, key: "c", at: 30)])
        #expect(store.entries == [fresh])
        store.record(image(5000, key: "huge", at: 60))
        #expect(store.entries.first?.dedupKey == "huge")
    }

    @Test("Shelf follows renamed files and forgets deleted ones")
    func shelfRoundTrip() throws {
        try withTemporaryDirectory { root in
            let archive = ShelfArchive(directory: root.appendingPathComponent("Store"))
            #expect(archive.load().isEmpty)
            let kept = root.appendingPathComponent("a.txt"), gone = root.appendingPathComponent("b.txt")
            try Data("12345".utf8).write(to: kept)
            try Data("x".utf8).write(to: gone)
            try archive.save([ShelfItem(url: kept, fileSize: 5), ShelfItem(url: gone, fileSize: 1)])

            try FileManager.default.moveItem(at: kept, to: root.appendingPathComponent("renamed.txt"))
            try FileManager.default.removeItem(at: gone)
            let loaded = archive.load()
            #expect(loaded.map(\.fileName) == ["renamed.txt"])
            #expect(loaded.first?.fileSize == 5)
        }
    }
}
