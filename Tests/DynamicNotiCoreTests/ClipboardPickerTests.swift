import DynamicNotiCore
import Testing

@Suite("Clipboard Picker Tests")
struct ClipboardPickerTests {
    private func action(_ keyCode: UInt16, command: Bool = false, other: Bool = false, searching: Bool = false) -> ClipboardPicker.Action? {
        ClipboardPicker.action(keyCode: keyCode, command: command, otherModifiers: other, isSearching: searching)
    }

    @Test("Selection stays inside the list")
    func selection() {
        var picker = ClipboardPicker()
        picker.move(by: -1, count: 3)
        #expect(picker.selection == 0)
        for _ in 0..<5 { picker.move(by: 1, count: 3) }
        #expect(picker.selection == 2)
        picker.selectFirst()
        #expect(picker.selection == 0)
        picker.move(by: 1, count: 0)
        #expect(picker.selection == 0)
    }

    @Test("Arrows, Return and digits act; letters go to the search field")
    func keys() {
        #expect(action(125) == .move(1))
        #expect(action(126) == .move(-1))
        #expect(action(36) == .pasteSelected)
        #expect(action(76) == .pasteSelected)
        #expect(action(18) == .paste(index: 0))
        #expect(action(25) == .paste(index: 8))
        #expect(action(0) == nil)
        #expect(action(29) == nil) // 0
        #expect(action(9, command: true) == nil) // ⌘V pastes into the search field
        #expect(action(18, other: true) == nil)
    }

    @Test("Digits are searched for once a search is typed, unless ⌘ is held")
    func digitsWhileSearching() {
        #expect(action(19, searching: true) == nil)
        #expect(action(19, command: true, searching: true) == .paste(index: 1))
        #expect(action(36, searching: true) == .pasteSelected)
    }
}
