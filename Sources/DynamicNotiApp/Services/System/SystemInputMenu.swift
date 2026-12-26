import Foundation

/// Hides and restores the macOS input menu, the same setting as
/// System Settings → Keyboard → "Show Input menu in menu bar".
@MainActor
public enum SystemInputMenu {
    private static let domain = "com.apple.TextInputMenu" as CFString
    private static let visibleKey = "visible" as CFString
    /// Remembers that this app hid the menu, so it never brings back one the user had hidden
    private static let hiddenByAppKey = "com.duyhung.notchspace.inputMenu.hiddenByApp"

    public static func setHidden(_ hidden: Bool) {
        let isVisible = CFPreferencesCopyAppValue(visibleKey, domain) as? Bool ?? true
        let hiddenByApp = UserDefaults.standard.bool(forKey: hiddenByAppKey)

        if hidden, isVisible {
            UserDefaults.standard.set(true, forKey: hiddenByAppKey)
            setVisible(false)
        } else if !hidden, hiddenByApp {
            UserDefaults.standard.removeObject(forKey: hiddenByAppKey)
            setVisible(true)
        }
    }

    private static func setVisible(_ visible: Bool) {
        CFPreferencesSetAppValue(visibleKey, visible as CFBoolean, domain)
        CFPreferencesAppSynchronize(domain)
    }
}
