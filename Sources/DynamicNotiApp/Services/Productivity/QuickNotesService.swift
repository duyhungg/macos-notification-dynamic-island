import AppKit
import Foundation

/// Auto-persisted instant scratchpad backed by UserDefaults for quick notes during calls or work.
@MainActor
public final class QuickNotesService {
    public var onTextChanged: ((String) -> Void)?

    public private(set) var text: String {
        didSet {
            defaults.set(text, forKey: storageKey)
            onTextChanged?(text)
        }
    }

    private let defaults: UserDefaults
    private let storageKey = "com.duyhung.dynamicnoti.quicknotes.v1"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.text = defaults.string(forKey: storageKey) ?? ""
    }

    public func updateText(_ newText: String) {
        guard newText != text else { return }
        text = newText
    }

    public func appendTimestampedLine() {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        let prefix = "[\(df.string(from: Date()))] • "
        if text.isEmpty {
            text = prefix
        } else if text.hasSuffix("\n") {
            text += prefix
        } else {
            text += "\n" + prefix
        }
    }

    public func copyAllToClipboard() {
        guard !text.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    public func clear() {
        text = ""
    }
}
