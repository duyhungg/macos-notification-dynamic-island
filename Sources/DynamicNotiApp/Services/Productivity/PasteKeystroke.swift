import AppKit
import Carbon

/// Presses ⌘V in the app that has the keyboard focus.
enum PasteKeystroke {
    static var isAllowed: Bool { AXIsProcessTrusted() }

    static func send() {
        guard let source = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        else { return }
        for event in [down, up] {
            event.flags = .maskCommand
            event.post(tap: .cgSessionEventTap)
        }
    }
}
