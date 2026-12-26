import AppKit
import Carbon

/// Presses keys in the app that has the keyboard focus.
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

    /// Types digits one by one, so a code never touches the clipboard and split code fields fill up too.
    @MainActor
    static func type(digits: String) async {
        let keyCodes = [
            kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4,
            kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9
        ]
        let source = CGEventSource(stateID: .combinedSessionState)
        for digit in digits {
            guard let value = digit.wholeNumberValue, keyCodes.indices.contains(value) else { continue }
            for isDown in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCodes[value]), keyDown: isDown)
                // Some keyboard layouts, such as Apple's Vietnamese one, put letters on the number row
                var text = Array(String(digit).utf16)
                event?.keyboardSetUnicodeString(stringLength: text.count, unicodeString: &text)
                event?.flags = []
                event?.post(tap: .cgSessionEventTap)
            }
            // Web pages move to the next box between digits
            try? await Task.sleep(for: .milliseconds(15))
        }
    }
}
