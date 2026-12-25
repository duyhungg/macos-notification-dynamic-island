import AppKit
import Carbon
import DynamicNotiCore

extension HotKeyCombo {
    var carbonModifiers: UInt32 {
        var flags = 0
        if control { flags |= controlKey }
        if option { flags |= optionKey }
        if shift { flags |= shiftKey }
        if command { flags |= cmdKey }
        return UInt32(flags)
    }

    init(event: NSEvent) {
        let flags = event.modifierFlags
        self.init(
            keyCode: event.keyCode,
            control: flags.contains(.control),
            option: flags.contains(.option),
            shift: flags.contains(.shift),
            command: flags.contains(.command)
        )
    }
}
