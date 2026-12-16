import Foundation
import CoreGraphics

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
