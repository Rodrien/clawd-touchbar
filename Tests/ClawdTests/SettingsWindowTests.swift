#if canImport(XCTest)
import XCTest
import AppKit
@testable import Clawd

/// The Settings window's tabs: each shows the current values, and each
/// control flips the matching switch straight away.
final class SettingsWindowTests: XCTestCase {

    /// AppSettings backed by plain variables, recording what was set.
    private final class Fake {
        var hasTouchBar = true
        var touchBar = true
        var menuBar = true
        var places: DisplayPlaces {
            .resolve(hasTouchBar: hasTouchBar, showOnTouchBar: touchBar, showInMenuBar: menuBar)
        }
        var pet: DesktopPetPlacement = .off
        var size: DesktopPetSize = .medium
        var seasonal = true
        var mixed = false
        var playful = true
        var demo = false
        var login: LoginItem.State = .off
        var manualSetupShown = 0

        var settings: AppSettings {
            AppSettings(
                hasTouchBar: hasTouchBar,
                showOnTouchBar: { self.places.touchBar },
                setShowOnTouchBar: { self.touchBar = $0; if !$0 { self.menuBar = true } },
                showInMenuBar: { self.places.menuBar },
                setShowInMenuBar: { self.menuBar = $0 },
                desktopPet: { self.pet },
                setDesktopPet: { self.pet = $0 },
                desktopPetSize: { self.size },
                setDesktopPetSize: { self.size = $0 },
                seasonalClawds: { self.seasonal },
                setSeasonalClawds: { self.seasonal = $0 },
                mixedOutfits: { self.mixed },
                setMixedOutfits: { self.mixed = $0 },
                playfulClawds: { self.playful },
                setPlayfulClawds: { self.playful = $0 },
                isDemoRunning: { self.demo },
                setDemoRunning: { self.demo = $0 },
                showManualSetup: { self.manualSetupShown += 1 },
                launchAtLogin: { self.login },
                setLaunchAtLogin: { self.login = $0 ? .on : .off }
            )
        }
    }

    private func loaded<P: SettingsPane>(_ pane: P) -> P {
        _ = pane.view
        return pane
    }

    /// What a click on a popup choice does.
    private func choose(_ index: Int, in popup: NSPopUpButton) {
        popup.selectItem(at: index)
        _ = popup.sendAction(popup.action, to: popup.target)
    }

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
    }

    func testWindow_hasOneTabPerArea() {
        let window = SettingsWindow(settings: Fake().settings)
        XCTAssertEqual(SettingsWindow.Pane.allCases.map(\.title),
                       ["General", "Desktop Pet", "Appearance", "Hooks", "Advanced"])
        let tabs = window.window?.contentViewController as? NSTabViewController
        XCTAssertEqual(tabs?.tabViewItems.map(\.label), SettingsWindow.Pane.allCases.map(\.title))
        XCTAssertEqual(tabs?.tabStyle, .toolbar)
        XCTAssertEqual(window.selectedPane, .general)
        for kind in SettingsWindow.Pane.allCases {
            XCTAssertNotNil(NSImage(systemSymbolName: kind.symbol, accessibilityDescription: nil), "\(kind) icon")
        }
    }

    // MARK: - General

    func testGeneral_touchBarMenuBarOrBoth() {
        let fake = Fake()
        let pane = loaded(GeneralPane(settings: fake.settings))
        XCTAssertEqual(pane.touchBarCheckbox.state, .on)
        XCTAssertEqual(pane.menuBarCheckbox.state, .on)
        XCTAssertTrue(pane.touchBarCheckbox.isEnabled)
        XCTAssertTrue(pane.menuBarCheckbox.isEnabled)

        // Touch Bar only: the menu bar icon goes, and the Touch Bar box locks.
        pane.menuBarCheckbox.performClick(nil)
        XCTAssertFalse(fake.menuBar)
        XCTAssertFalse(pane.touchBarCheckbox.isEnabled, "the only place left can't be unchecked")
        XCTAssertTrue(pane.displayCaption.stringValue.contains("open Clawd again"))

        // Back to both, then menu bar only.
        pane.menuBarCheckbox.performClick(nil)
        pane.touchBarCheckbox.performClick(nil)
        XCTAssertFalse(fake.touchBar)
        XCTAssertEqual(pane.menuBarCheckbox.state, .on)
        XCTAssertFalse(pane.menuBarCheckbox.isEnabled, "the menu bar stays while the Touch Bar is off")
    }

    func testGeneral_touchBarOffBringsTheMenuBarBack() {
        let fake = Fake()
        fake.menuBar = false
        let pane = loaded(GeneralPane(settings: fake.settings))
        XCTAssertEqual(pane.menuBarCheckbox.state, .off)
        XCTAssertFalse(pane.touchBarCheckbox.isEnabled)
        fake.touchBar = false   // e.g. changed while the window was closed
        pane.refresh()
        XCTAssertEqual(pane.menuBarCheckbox.state, .on, "shows where Clawd really is")
    }

    func testGeneral_noTouchBarMeansMenuBarOnly() {
        let fake = Fake()
        fake.hasTouchBar = false
        let pane = loaded(GeneralPane(settings: fake.settings))
        XCTAssertEqual(pane.touchBarCheckbox.state, .off)
        XCTAssertFalse(pane.touchBarCheckbox.isEnabled)
        XCTAssertEqual(pane.menuBarCheckbox.state, .on)
        XCTAssertFalse(pane.menuBarCheckbox.isEnabled)
        XCTAssertTrue(pane.displayCaption.stringValue.contains("no Touch Bar"))
    }

    func testGeneral_launchAtLogin() {
        let fake = Fake()
        fake.login = .needsApproval
        let pane = loaded(GeneralPane(settings: fake.settings))
        XCTAssertEqual(pane.loginCheckbox.state, .on, "registered, waiting for approval")
        XCTAssertFalse(pane.loginCaption.isHidden)
        pane.loginCheckbox.performClick(nil)
        XCTAssertEqual(fake.login, .off)
        XCTAssertTrue(pane.loginCaption.isHidden)
        pane.loginCheckbox.performClick(nil)
        XCTAssertEqual(fake.login, .on)
    }

    // MARK: - Desktop pet

    func testDesktopPet_placementAndSize() {
        let fake = Fake()
        let pane = loaded(DesktopPetPane(settings: fake.settings))
        XCTAssertEqual(pane.placementPopup.itemTitles, ["Off", "Along the Dock", "Beside the Dock"])
        XCTAssertFalse(pane.sizePopup.isEnabled, "no size to pick while the pet is off")

        choose(2, in: pane.placementPopup)
        XCTAssertEqual(fake.pet, .besideDock)
        XCTAssertTrue(pane.sizePopup.isEnabled)
        XCTAssertEqual(pane.placementCaption.stringValue, DesktopPetPane.describe(.besideDock))

        XCTAssertEqual(pane.sizePopup.titleOfSelectedItem, "Medium (~30 pt)")
        choose(0, in: pane.sizePopup)
        XCTAssertEqual(fake.size, .extraSmall)
    }

    // MARK: - Appearance

    func testAppearance_turnsSeasonalClawdsOff() {
        let fake = Fake()
        let pane = AppearancePane(settings: fake.settings)
        pane.today = {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC")!
            return calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 12))!
        }
        _ = pane.view
        XCTAssertEqual(pane.seasonalCheckbox.state, .on)
        XCTAssertTrue(pane.seasonalCaption.stringValue.contains("Uncheck"))
        pane.seasonalCheckbox.performClick(nil)
        XCTAssertFalse(fake.seasonal)
        XCTAssertTrue(pane.seasonalCaption.stringValue.hasPrefix("Check"))
    }

    func testAppearance_mixesOutfitsOnlyWhileDressingUp() {
        let fake = Fake()
        let pane = loaded(AppearancePane(settings: fake.settings))
        XCTAssertEqual(pane.mixedCheckbox.state, .off)
        XCTAssertTrue(pane.mixedCheckbox.isEnabled)
        pane.mixedCheckbox.performClick(nil)
        XCTAssertTrue(fake.mixed)
        XCTAssertTrue(pane.seasonalCaption.stringValue.contains("random"))

        pane.seasonalCheckbox.performClick(nil)
        XCTAssertFalse(pane.mixedCheckbox.isEnabled)
        XCTAssertEqual(pane.mixedCheckbox.state, .on, "remembered for next time")
        XCTAssertTrue(fake.mixed)
        XCTAssertTrue(pane.seasonalCaption.stringValue.hasPrefix("Clawds won't dress up"))
    }

    func testAppearance_turnsPlayfulClawdsOff() {
        let fake = Fake()
        let pane = loaded(AppearancePane(settings: fake.settings))
        XCTAssertEqual(pane.playfulCheckbox.state, .on)
        XCTAssertTrue(pane.playfulCaption.stringValue.contains("high-five"))
        pane.playfulCheckbox.performClick(nil)
        XCTAssertFalse(fake.playful)
        XCTAssertEqual(pane.playfulCaption.stringValue, AppearancePane.playfulCaption(enabled: false))
    }

    func testAppearance_captionSaysWhatsOnOrWhatsNext() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        func caption(_ month: Int, _ day: Int, _ enabled: Bool) -> String {
            let date = utc.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))!
            return AppearancePane.seasonalCaption(enabled: enabled, on: date, calendar: utc)
        }
        XCTAssertEqual(caption(12, 22, true),
                       "Clawds are wearing Santa hats for the holidays until January 6. Uncheck to take them off.")
        XCTAssertEqual(caption(10, 31, false), "Check to give every Clawd a witch hat for Halloween until October 31.")
        XCTAssertEqual(caption(2, 12, true),
                       "Clawds are wearing hearts for Valentine's Day until February 14. Uncheck to take them off.")
        XCTAssertEqual(caption(3, 1, true), "Next up: green top hats for St. Patrick's Day, March 15 to March 17.")
        XCTAssertEqual(caption(4, 1, false),
                       "Clawds won't dress up. Check to get party hats for Clawd's birthday, May 30 to May 31.")
        XCTAssertEqual(caption(11, 1, true), "Next up: Santa hats for the holidays, December 1 to January 6.")
    }

    // MARK: - Hooks

    func testHooks_panelAndManualSetup() throws {
        let fake = Fake()
        let pane = loaded(HooksPane(settings: fake.settings))
        XCTAssertTrue(pane.hookPanel.isDescendant(of: pane.view))
        let manual = try XCTUnwrap(allSubviews(of: pane.view).compactMap { $0 as? NSButton }
            .first { $0.title == "Set Up by Hand…" })
        manual.performClick(nil)
        XCTAssertEqual(fake.manualSetupShown, 1)
    }

    func testHookPanel_wording() {
        let fresh = HookSetupPanel.presentation(status: .notInstalled, pluginEnabled: false)
        XCTAssertEqual(fresh.installTitle, "Install Hooks")
        XCTAssertTrue(fresh.installEnabled)
        XCTAssertFalse(fresh.removeEnabled)
        let done = HookSetupPanel.presentation(status: .installed, pluginEnabled: false)
        XCTAssertEqual(done.installTitle, "Hooks Installed")
        XCTAssertFalse(done.installEnabled)
        XCTAssertEqual(done.tone, .good)
        let twice = HookSetupPanel.presentation(status: .installed, pluginEnabled: true)
        XCTAssertEqual(twice.message, HookSetupPanel.duplicateWarning)
        XCTAssertEqual(twice.tone, .warning)
        let viaPlugin = HookSetupPanel.presentation(status: .notInstalled, pluginEnabled: true)
        XCTAssertFalse(viaPlugin.removeEnabled)
        XCTAssertEqual(viaPlugin.tone, .good)
        let partial = HookSetupPanel.presentation(status: .partial(missing: ["Stop"], outdated: []), pluginEnabled: false)
        XCTAssertEqual(partial.installTitle, "Update Hooks")
        XCTAssertTrue(partial.removeEnabled)
    }

    // MARK: - Advanced

    func testAdvanced_demoNeedsAStage() {
        let fake = Fake()
        fake.touchBar = false
        let pane = loaded(AdvancedPane(settings: fake.settings))
        XCTAssertFalse(pane.demoCheckbox.isEnabled, "nothing on screen to cycle")

        fake.touchBar = true
        pane.refresh()
        XCTAssertTrue(pane.demoCheckbox.isEnabled)
        pane.demoCheckbox.performClick(nil)
        XCTAssertTrue(fake.demo)
        pane.demoCheckbox.performClick(nil)
        XCTAssertFalse(fake.demo)
    }

    private func allSubviews(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(allSubviews)
    }
}
#endif
