import Foundation
import Testing
@testable import DynamicNotiCore

@Suite("Preferences Tests")
struct PreferencesTests {
    @Test("Settings saved by older versions load with defaults for new options")
    func decodesOldSettings() throws {
        let old = Data(#"{"isEnabled":true,"enableQuickNotes":false,"hoverDwellMs":300}"#.utf8)
        let prefs = try JSONDecoder().decode(PreferencesSnapshot.self, from: old)
        #expect(prefs.hoverDwellMs == 300)
        #expect(prefs.openHotKey == .optionSpace)
        #expect(prefs.languageHotKey == .controlSpace)
        #expect(prefs.clipboardHotKey == .optionV && prefs.codesHotKey == .optionA && prefs.enableCodes)
        #expect(prefs.saveClipboardHistory)
        #expect(prefs.replaceSystemVolumeHUD && prefs.hideSystemInputMenu)
        #expect(prefs.defaultTab == nil)
        #expect(prefs.enabledTabs == IslandTab.allCases.filter { $0 != .notes })
        #expect(prefs.textShortcuts.map(\.abbreviation) == ["ko", "dc", "đc", "ntn"])
    }

    @Test("New options survive saving")
    func roundTrip() throws {
        var prefs = PreferencesSnapshot()
        prefs.moveTab(.system, by: -1)
        prefs.defaultTab = .notes
        prefs.openHotKey = HotKeyCombo(keyCode: 45, option: true, command: true)
        prefs.lunarAnniversaries = [LunarAnniversary(title: "Giỗ bà", day: 20, month: 11)]
        prefs.textShortcuts = []
        prefs.replaceSystemVolumeHUD = false
        prefs.hideSystemInputMenu = false
        prefs.enableCodes = false
        prefs.codesHotKey = HotKeyCombo(keyCode: 0, control: true, option: true)
        let decoded = try JSONDecoder().decode(PreferencesSnapshot.self, from: JSONEncoder().encode(prefs))
        #expect(decoded == prefs)
    }

    @Test("Tab order and opening tab follow which tabs are on")
    func tabs() {
        var prefs = PreferencesSnapshot()
        prefs.moveTab(.media, by: -1)
        #expect(prefs.enabledTabs == IslandTab.allCases)
        prefs.moveTab(.system, by: -1)
        #expect(prefs.enabledTabs.suffix(2) == [.system, .mirror])
        prefs.tabOrder = [.notes, .notes]
        #expect(prefs.orderedTabs.count == IslandTab.allCases.count)
        #expect(prefs.orderedTabs.first == .notes)
        prefs.defaultTab = .notes
        #expect(prefs.openingTab == .notes)
        prefs.enableQuickNotes = false
        #expect(prefs.openingTab == nil)
    }

    @Test("Shortcuts need a modifier and read naturally")
    func hotKeys() {
        #expect(HotKeyCombo.optionSpace.displayName == "⌥Space")
        #expect(HotKeyCombo(keyCode: 45, control: true, option: true, shift: true, command: true).displayName == "⌃⌥⇧⌘N")
        #expect(!HotKeyCombo(keyCode: 45).isUsable)
        #expect(!HotKeyCombo(keyCode: 45, shift: true).isUsable)
        #expect(HotKeyCombo(keyCode: 96).isUsable)
        #expect(!HotKeyCombo(keyCode: 200, command: true).isUsable)
    }

    @Test("Focus timer only undoes the Quiet Focus it started")
    func timerFocusLink() {
        var link = TimerFocusLink()
        #expect(link.update(isFocusing: true, isQuietFocusActive: false) == true)
        #expect(link.update(isFocusing: true, isQuietFocusActive: true) == nil)
        #expect(link.update(isFocusing: false, isQuietFocusActive: true) == false)

        // Already quiet before the timer: stays quiet afterwards
        #expect(link.update(isFocusing: true, isQuietFocusActive: true) == nil)
        #expect(link.update(isFocusing: false, isQuietFocusActive: true) == nil)

        // Switched off by hand mid-session: not switched back on by later ticks
        #expect(link.update(isFocusing: true, isQuietFocusActive: false) == true)
        link.userDidToggle()
        #expect(link.update(isFocusing: true, isQuietFocusActive: false) == nil)
        #expect(link.update(isFocusing: false, isQuietFocusActive: false) == nil)
    }
}
