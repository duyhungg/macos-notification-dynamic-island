import Foundation
import Testing
@testable import DynamicNotiCore

@Suite("ClipboardHistoryStore Tests")
struct ClipboardHistoryStoreTests {

    @Test("Classifies URLs, Hex colors, and plain text accurately")
    func classifiesTextVariants() throws {
        let colorEntry = try #require(ClipboardHistoryStore.classifyText("#34C759"))
        if case .colorHex(let hex, _) = colorEntry.kind {
            #expect(hex == "#34C759")
        } else {
            Issue.record("Expected colorHex classification")
        }

        let urlEntry = try #require(ClipboardHistoryStore.classifyText("https://apple.com/macos"))
        #expect(urlEntry.kind == .url("https://apple.com/macos"))

        let textEntry = try #require(ClipboardHistoryStore.classifyText("   Hello DynamicNoti  "))
        #expect(textEntry.kind == .text("   Hello DynamicNoti  "))
        #expect(textEntry.previewText == "Hello DynamicNoti")

        #expect(ClipboardHistoryStore.classifyText("   \n  ") == nil)
    }

    @Test("Deduplicates entries, respects pins at top, and caps unpinned items")
    func deduplicatesPinsAndTrims() throws {
        var store = ClipboardHistoryStore(maxUnpinnedItems: 3)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        let e1 = try #require(ClipboardHistoryStore.classifyText("First", copiedAt: t0))
        let e2 = try #require(ClipboardHistoryStore.classifyText("Second", copiedAt: t0.addingTimeInterval(1)))
        let e3 = try #require(ClipboardHistoryStore.classifyText("Third", copiedAt: t0.addingTimeInterval(2)))
        store.record(e1)
        store.record(e2)
        store.record(e3)

        // Pin "First"
        store.togglePin(id: e1.id)
        #expect(store.entries.first?.previewText == "First")

        // Adding 2 more unpinned items should evict oldest unpinned ("Second"), keeping pinned "First"
        let e4 = try #require(ClipboardHistoryStore.classifyText("Fourth", copiedAt: t0.addingTimeInterval(3)))
        let e5 = try #require(ClipboardHistoryStore.classifyText("Fifth", copiedAt: t0.addingTimeInterval(4)))
        store.record(e4)
        store.record(e5)

        let previews = store.entries.map(\.previewText)
        #expect(previews == ["First", "Fifth", "Fourth", "Third"])

        // Re-copying "Third" updates timestamp & preserves unpinned order without duplicating
        let e3Again = try #require(ClipboardHistoryStore.classifyText("Third", copiedAt: t0.addingTimeInterval(5)))
        store.record(e3Again)
        #expect(store.entries.map(\.previewText) == ["First", "Third", "Fifth", "Fourth"])

        // Search filtering works case-insensitively
        #expect(store.filtered(by: "fou").map(\.previewText) == ["Fourth"])

        // Clearing unpinned preserves pinned item
        store.clearUnpinned()
        #expect(store.entries.map(\.previewText) == ["First"])
    }
}
