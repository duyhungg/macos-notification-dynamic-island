import AppKit
import DynamicNotiCore
import Foundation

/// Manages temporary stashed files dropped onto the Dynamic Island
/// and invokes native macOS AirDrop sharing via NSSharingService.
@MainActor
public final class FileShelfService {
    public var onItemsChanged: (([ShelfItem]) -> Void)?
    public private(set) var items: [ShelfItem] = []

    public init() {}

    public func addFiles(_ urls: [URL]) {
        let fm = FileManager.default
        var added = false

        for url in urls {
            guard url.isFileURL else { continue }
            if items.contains(where: { $0.url == url }) { continue }
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            let item = ShelfItem(url: url, fileSize: size)
            items.insert(item, at: 0)
            added = true
        }

        if items.count > 16 {
            items = Array(items.prefix(16))
        }

        if added {
            onItemsChanged?(items)
        }
    }

    public func removeItem(id: UUID) {
        items.removeAll { $0.id == id }
        onItemsChanged?(items)
    }

    public func clearAll() {
        items.removeAll()
        onItemsChanged?(items)
    }

    public func openItem(_ item: ShelfItem) {
        NSWorkspace.shared.open(item.url)
    }

    public func revealInFinder(_ item: ShelfItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    public func shareViaAirDrop(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard let airDrop = NSSharingService(named: .sendViaAirDrop) else { return }
        if airDrop.canPerform(withItems: urls) {
            airDrop.perform(withItems: urls)
        }
    }

    public func copyItemToPasteboard(_ item: ShelfItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let ext = item.url.pathExtension.lowercased()
        if ["png", "jpg", "jpeg", "heic", "tiff", "gif", "webp"].contains(ext),
           let image = NSImage(contentsOf: item.url) {
            pb.writeObjects([image, item.url as NSURL])
        } else {
            pb.writeObjects([item.url as NSURL])
        }
    }

    public func icon(for item: ShelfItem) -> NSImage {
        NSWorkspace.shared.icon(forFile: item.url.path)
    }
}
