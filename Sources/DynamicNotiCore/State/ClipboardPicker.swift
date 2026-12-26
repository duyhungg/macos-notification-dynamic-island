import Foundation

/// Keyboard selection in the clipboard list opened with its shortcut: arrows move, Return or a digit pastes.
public struct ClipboardPicker: Sendable, Equatable {
    public enum Action: Sendable, Equatable {
        case move(Int)
        case pasteSelected
        case paste(index: Int)
    }

    public private(set) var selection = 0

    public init() {}

    public mutating func move(by offset: Int, count: Int) {
        selection = min(max(selection + offset, 0), max(count - 1, 0))
    }

    /// The first match is what the user most likely wants after typing a search.
    public mutating func selectFirst() {
        selection = 0
    }

    /// What a key does, or `nil` when it belongs to the search field.
    /// Digits pick an entry until a search is typed; with ⌘ they always do.
    public static func action(keyCode: UInt16, command: Bool, otherModifiers: Bool, isSearching: Bool) -> Action? {
        guard !otherModifiers else { return nil }
        switch keyCode {
        case 125: return command ? nil : .move(1)
        case 126: return command ? nil : .move(-1)
        case 36, 76: return command ? nil : .pasteSelected
        default:
            guard command || !isSearching, let index = digitKeyCodes.firstIndex(of: keyCode) else { return nil }
            return .paste(index: index)
        }
    }

    /// Keys 1 to 9 in the top row
    private static let digitKeyCodes: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
}
