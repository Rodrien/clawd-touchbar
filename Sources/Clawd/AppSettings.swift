import AppKit
import ServiceManagement

/// The app's switches, as the Settings window and the menu bar menu see them.
/// AppDelegate fills in the closures; tests pass fakes.
struct AppSettings {
    var hasTouchBar: Bool
    /// Clawds are on the Touch Bar now (false on Macs without one).
    var showOnTouchBar: () -> Bool
    var setShowOnTouchBar: (Bool) -> Void
    /// The menu bar icon shows now. Always true while the Touch Bar is off.
    var showInMenuBar: () -> Bool
    var setShowInMenuBar: (Bool) -> Void
    var desktopPet: () -> DesktopPetPlacement
    var setDesktopPet: (DesktopPetPlacement) -> Void
    var desktopPetSize: () -> DesktopPetSize
    var setDesktopPetSize: (DesktopPetSize) -> Void
    var seasonalClawds: () -> Bool = { Preferences.seasonalOutfits }
    var setSeasonalClawds: (Bool) -> Void = { Preferences.seasonalOutfits = $0 }
    /// Each Clawd wears a random outfit, whatever the date.
    var mixedOutfits: () -> Bool = { Preferences.mixedOutfits }
    var setMixedOutfits: (Bool) -> Void = { Preferences.mixedOutfits = $0 }
    /// Clawds high-five when they meet.
    var playfulClawds: () -> Bool = { Preferences.playfulClawds }
    var setPlayfulClawds: (Bool) -> Void = { Preferences.playfulClawds = $0 }
    var isDemoRunning: () -> Bool
    var setDemoRunning: (Bool) -> Void
    /// Opens the setup window with the hooks snippet.
    var showManualSetup: () -> Void
    var launchAtLogin: () -> LoginItem.State = { LoginItem.state }
    var setLaunchAtLogin: (Bool) -> Void = { LoginItem.set($0) }

    /// Demo mode drives Clawds on a stage, so it needs one showing.
    var canRunDemo: Bool { showOnTouchBar() || desktopPet() != .off }
}

/// Launch at Login, through the system's login items.
enum LoginItem {
    enum State: Equatable {
        case on, off
        /// Registered, but the user still has to allow it in System Settings.
        case needsApproval
    }

    static var state: State {
        switch SMAppService.mainApp.status {
        case .enabled: return .on
        case .requiresApproval: return .needsApproval
        default: return .off
        }
    }

    /// Turns it on or off. Turning it on may need approval in System
    /// Settings › General › Login Items, which is opened when it does.
    static func set(_ on: Bool) {
        let service = SMAppService.mainApp
        do {
            if on {
                if service.status != .enabled { try service.register() }
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            } else if service.status != .notRegistered {
                try service.unregister()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change Launch at Login"
            alert.informativeText = error.localizedDescription
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }
}
