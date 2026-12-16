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

/// Where desktop-pet Clawds walk, if anywhere. Independent of `DisplayMode`,
/// so a Touch Bar Mac can show both.
enum DesktopPetPlacement: String, CaseIterable {
    /// No desktop window.
    case off
    /// Along the bottom of the screen, standing on top of a visible bottom
    /// Dock, or on the screen edge when the Dock hides or sits on a side.
    case alongDock
    /// In the empty strips left and right of a bottom Dock, never over it.
    case besideDock
}

extension Preferences {
    private static let desktopPetKey = "desktopPet"

    static var desktopPetPlacement: DesktopPetPlacement {
        get { UserDefaults.standard.string(forKey: desktopPetKey).flatMap(DesktopPetPlacement.init) ?? .off }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: desktopPetKey) }
    }
}
