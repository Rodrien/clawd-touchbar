import Foundation
import CoreGraphics

/// User settings, persisted in UserDefaults (dev.bhavya.clawd-touchbar).
///
/// Where Clawd shows up: the Touch Bar, the menu bar, or both. The app keeps
/// at least one on (see `AppDelegate`); the desktop pet is separate.
enum Preferences {
    /// Before the two checkboxes there was one choice, "touchBar" (Touch Bar
    /// plus menu bar icon) or "menuBarOnly". Still read, to carry it over.
    private static let legacyDisplayModeKey = "displayMode"
    private static let showOnTouchBarKey = "showOnTouchBar"
    private static let showInMenuBarKey = "showInMenuBar"

    /// Walking Clawds on the Touch Bar. On by default. Macs without a Touch
    /// Bar ignore it.
    static var showOnTouchBar: Bool {
        get {
            if let value = UserDefaults.standard.object(forKey: showOnTouchBarKey) as? Bool { return value }
            return UserDefaults.standard.string(forKey: legacyDisplayModeKey) != "menuBarOnly"
        }
        set { UserDefaults.standard.set(newValue, forKey: showOnTouchBarKey) }
    }

    /// The menu bar icon with the session list. On by default.
    static var showInMenuBar: Bool {
        get { UserDefaults.standard.object(forKey: showInMenuBarKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: showInMenuBarKey) }
    }
}

/// Where desktop-pet Clawds walk, if anywhere. Independent of the Touch Bar
/// and menu bar settings, so a Touch Bar Mac can show Clawds in both places.
enum DesktopPetPlacement: String, CaseIterable {
    /// No desktop window.
    case off
    /// Along the bottom of the screen, standing on top of a visible bottom
    /// Dock, or on the screen edge when the Dock hides or sits on a side.
    case alongDock
    /// In the empty strips left and right of a bottom Dock, never over it.
    case besideDock
}

/// How big desktop-pet Clawds are drawn, in points per sprite pixel. Clawd
/// is about 60 sprite pixels tall, so Medium is ~30pt. Extra Small matches the
/// Touch Bar (0.25), the smallest that still reads as Clawd.
enum DesktopPetSize: String, CaseIterable {
    case extraSmall, small, medium, large, extraLarge

    var pointsPerSpritePixel: CGFloat {
        switch self {
        case .extraSmall: return 0.25
        case .small:      return 0.375
        case .medium:     return 0.5
        case .large:      return 0.75
        case .extraLarge: return 1.0
        }
    }

    var title: String {
        switch self {
        case .extraSmall: return "Extra Small"
        case .small:      return "Small"
        case .medium:     return "Medium"
        case .large:      return "Large"
        case .extraLarge: return "Extra Large"
        }
    }

    /// Clawd's approximate on-screen height, for the menu.
    var approximateHeight: Int { Int((60 * pointsPerSpritePixel).rounded()) }
}

extension Preferences {
    private static let desktopPetKey = "desktopPet"
    private static let desktopPetSizeKey = "desktopPetSize"

    static var desktopPetSize: DesktopPetSize {
        get { UserDefaults.standard.string(forKey: desktopPetSizeKey).flatMap(DesktopPetSize.init) ?? .medium }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: desktopPetSizeKey) }
    }

    static var desktopPetPlacement: DesktopPetPlacement {
        get { UserDefaults.standard.string(forKey: desktopPetKey).flatMap(DesktopPetPlacement.init) ?? .off }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: desktopPetKey) }
    }
}

/// Where Clawd actually shows, given the settings: on the Touch Bar only on
/// Macs that have one, and in the menu bar whenever it isn't on the Touch
/// Bar, so it never disappears altogether.
struct DisplayPlaces: Equatable {
    var touchBar: Bool
    var menuBar: Bool

    static func resolve(hasTouchBar: Bool, showOnTouchBar: Bool, showInMenuBar: Bool) -> DisplayPlaces {
        let touchBar = hasTouchBar && showOnTouchBar
        return DisplayPlaces(touchBar: touchBar, menuBar: !touchBar || showInMenuBar)
    }
}
