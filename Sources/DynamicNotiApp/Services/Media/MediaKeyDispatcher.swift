import AppKit
import CoreGraphics
import Foundation
import IOKit
import IOKit.hidsystem

/// Dispatches genuine macOS hardware media key events (Play/Pause, Next, Previous)
/// via IOKit HID (`IOHIDPostEvent`) so browsers (Chrome, Safari, Arc, Brave, Edge, Firefox)
/// and all macOS media apps respond identically to pressing F7 / F8 / F9 on the keyboard.
public enum MediaKeyDispatcher {
    public enum Key: Int32, Sendable {
        case playPause = 16 // NX_KEYTYPE_PLAY
        case next = 17      // NX_KEYTYPE_NEXT
        case previous = 18  // NX_KEYTYPE_PREVIOUS
    }

    public static var hasAccessibilityAccess: Bool {
        CGPreflightPostEventAccess()
    }

    @discardableResult
    public static func requestAccessibilityAccess() -> Bool {
        CGRequestPostEventAccess()
    }

    /// Sends a hardware media key press+release.
    /// Returns `true` if Accessibility permission is granted and the HID event was posted;
    /// returns `false` if Accessibility permission has not been granted yet.
    @discardableResult
    public static func send(_ key: Key) -> Bool {
        guard CGPreflightPostEventAccess() else {
            return false
        }

        let postedHID = postViaIOHID(keyType: key.rawValue)
        if postedHID {
            return true
        }

        // Secondary fallback via NSEvent -> CGEvent
        postViaNSEvent(keyType: key.rawValue)
        return true
    }

    @available(macOS, deprecated: 11.0)
    private static func postViaIOHID(keyType: Int32) -> Bool {
        let matching = IOServiceMatching(kIOHIDSystemClass)
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }

        var connect: io_connect_t = 0
        let openResult = IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connect)
        guard openResult == KERN_SUCCESS else { return false }
        defer { IOServiceClose(connect) }

        func post(down: Bool) -> kern_return_t {
            var event = NXEventData()
            event.compound.subType = Int16(NX_SUBTYPE_AUX_CONTROL_BUTTONS)
            let stateBits: Int32 = down ? 0x0A00 : 0x0B00
            event.compound.misc.L.0 = (keyType << 16) | stateBits
            event.compound.misc.L.1 = -1

            return IOHIDPostEvent(
                connect,
                UInt32(NX_SYSDEFINED),
                IOGPoint(x: 0, y: 0),
                &event,
                UInt32(kNXEventDataVersion),
                0,
                0
            )
        }

        let downRes = post(down: true)
        let upRes = post(down: false)
        return downRes == KERN_SUCCESS && upRes == KERN_SUCCESS
    }

    private static func postViaNSEvent(keyType: Int32) {
        func post(down: Bool) {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data1 = Int((keyType << 16) | (down ? 0xA00 : 0xB00))
            guard let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            ) else { return }
            event.cgEvent?.post(tap: .cghidEventTap)
        }
        post(down: true)
        post(down: false)
    }
}
