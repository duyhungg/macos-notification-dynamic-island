import Foundation

public enum ClipboardContentKind: Sendable, Equatable {
    case text(String)
    case url(String)
    case colorHex(String, IslandColor)
    case image(Data, pixelWidth: Int, pixelHeight: Int)
}

public struct ClipboardEntry: Sendable, Equatable, Identifiable {
    public let id: UUID
    public var kind: ClipboardContentKind
    public var previewText: String
    public var dedupKey: String
    public var isPinned: Bool
    public var copiedAt: Date
    /// Small preview for images, so lists never decode the full-size original.
    public var thumbnail: Data?

    public init(
        id: UUID = UUID(),
        kind: ClipboardContentKind,
        previewText: String,
        dedupKey: String,
        isPinned: Bool = false,
        copiedAt: Date = Date(),
        thumbnail: Data? = nil
    ) {
        self.id = id
        self.kind = kind
        self.previewText = previewText
        self.dedupKey = dedupKey
        self.isPinned = isPinned
        self.copiedAt = copiedAt
        self.thumbnail = thumbnail
    }

    var imageByteCount: Int {
        if case .image(let data, _, _) = kind { return data.count }
        return 0
    }
}

/// Deterministic, pure-Swift clipboard history manager supporting deduplication,
/// pinning, search filtering, and bounded unpinned capacity.
public struct ClipboardHistoryStore: Sendable, Equatable {
    public let maxUnpinnedItems: Int
    /// Images are kept at full quality, so older ones make room once they add up to this much.
    public let maxUnpinnedImageBytes: Int
    public private(set) var entries: [ClipboardEntry] = []

    public init(maxUnpinnedItems: Int = 20, maxUnpinnedImageBytes: Int = 150_000_000) {
        self.maxUnpinnedItems = max(1, maxUnpinnedItems)
        self.maxUnpinnedImageBytes = maxUnpinnedImageBytes
    }

    /// Adds entries saved by an earlier launch; anything copied since then wins over its saved duplicate.
    public mutating func restore(_ saved: [ClipboardEntry]) {
        let known = Set(entries.map(\.dedupKey))
        entries += saved.filter { !known.contains($0.dedupKey) }
        sortAndTrim()
    }

    public mutating func record(_ entry: ClipboardEntry) {
        var next = entry
        if let existingIdx = entries.firstIndex(where: { $0.dedupKey == entry.dedupKey }) {
            next.isPinned = entries[existingIdx].isPinned
            entries.remove(at: existingIdx)
        }
        entries.insert(next, at: 0)
        sortAndTrim()
    }

    public mutating func togglePin(id: UUID) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[idx].isPinned.toggle()
        sortAndTrim()
    }

    public mutating func remove(id: UUID) {
        entries.removeAll { $0.id == id }
    }

    public mutating func clearUnpinned() {
        entries.removeAll { !$0.isPinned }
    }

    public mutating func clearAll() {
        entries.removeAll()
    }

    public func filtered(by query: String) -> [ClipboardEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return entries }
        let lower = trimmed.lowercased()
        return entries.filter { $0.previewText.lowercased().contains(lower) }
    }

    private mutating func sortAndTrim() {
        let pinned = entries.filter(\.isPinned).sorted { $0.copiedAt > $1.copiedAt }
        let unpinned = entries.filter { !$0.isPinned }.sorted { $0.copiedAt > $1.copiedAt }
        var imageBytes = 0
        let kept = unpinned.prefix(maxUnpinnedItems).enumerated().filter { index, entry in
            imageBytes += entry.imageByteCount
            // The newest copy always stays, however large it is
            return index == 0 || entry.imageByteCount == 0 || imageBytes <= maxUnpinnedImageBytes
        }
        entries = pinned + kept.map(\.element)
    }

    /// Detects whether a plain copied string is a URL or a hex color (`#RRGGBB` / `RRGGBB`).
    public static func classifyText(_ rawText: String, copiedAt: Date = Date()) -> ClipboardEntry? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Hex color check (#RGB or #RRGGBB)
        if trimmed.hasPrefix("#"), trimmed.count == 7, let color = IslandColor(hex: trimmed) {
            return ClipboardEntry(
                kind: .colorHex(trimmed.uppercased(), color),
                previewText: trimmed.uppercased(),
                dedupKey: "text:\(rawText)",
                copiedAt: copiedAt
            )
        }

        // URL check
        if (trimmed.hasPrefix("https://") || trimmed.hasPrefix("http://")),
           !trimmed.contains(" "),
           !trimmed.contains("\n"),
           URL(string: trimmed) != nil {
            return ClipboardEntry(
                kind: .url(trimmed),
                previewText: trimmed,
                dedupKey: "text:\(rawText)",
                copiedAt: copiedAt
            )
        }

        let compact = rawText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        let preview = compact.count > 140 ? String(compact.prefix(140)) + "…" : compact

        return ClipboardEntry(
            kind: .text(rawText),
            previewText: preview,
            dedupKey: "text:\(rawText)",
            copiedAt: copiedAt
        )
    }
}
