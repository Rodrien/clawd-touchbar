import Foundation

/// Where Clawd shows up.
enum DisplayMode: String {
    /// Walking Clawds on the Touch Bar, plus the menu bar item.
    case touchBar
    /// Menu bar item only. The only option on Macs without a Touch Bar.
    case menuBarOnly
}

/// User settings, persisted in UserDefaults (dev.bhavya.clawd-touchbar).
enum Preferences {
    private static let displayModeKey = "displayMode"

    /// What the user picked. Macs without a Touch Bar run menu-bar-only
    /// regardless; see `AppDelegate.effectiveDisplayMode`.
    static var preferredDisplayMode: DisplayMode {
        get { UserDefaults.standard.string(forKey: displayModeKey).flatMap(DisplayMode.init) ?? .touchBar }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: displayModeKey) }
    }
}
