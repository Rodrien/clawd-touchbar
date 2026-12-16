import AppKit

/// The Dock settings that decide its size, read from the `com.apple.dock`
/// preferences domain. Reading another app's preferences needs no permission.
struct DockPrefs: Equatable {
    /// "bottom", "left" or "right". Missing means bottom.
    var orientation: String?
    /// Icon size in points (the "Size" slider). The Dock defaults to 48 when unset.
    var tileSize: CGFloat = 48
    var autohide = false
    var magnification = false
    /// Magnified icon size; only matters when `magnification` is on.
    var largeSize: CGFloat = 0
    /// Pinned apps. Finder is not in this list; it is always shown.
    var pinnedApps = 0
    /// Pinned folders, stacks and files on the right of the separator. Trash is extra.
    var pinnedOthers = 0
    /// "Show suggested and recent apps in Dock". On unless turned off.
    var showRecents = true
    var recentApps = 0
    /// Running apps with a Dock icon that aren't pinned (filled in by the caller,
    /// from NSWorkspace; not part of the Dock's preferences).
    var runningUnpinned = 0

    static let domain = "com.apple.dock"

    /// Current values. Synchronizes first so changes the Dock made since the
    /// last read show up.
    static func read() -> DockPrefs {
        let app = domain as CFString
        CFPreferencesAppSynchronize(app)
        func value(_ key: String) -> Any? { CFPreferencesCopyAppValue(key as CFString, app) }

        var prefs = DockPrefs()
        prefs.orientation = value("orientation") as? String
        if let size = (value("tilesize") as? NSNumber)?.doubleValue, size > 0 { prefs.tileSize = size }
        prefs.autohide = (value("autohide") as? NSNumber)?.boolValue ?? false
        prefs.magnification = (value("magnification") as? NSNumber)?.boolValue ?? false
        prefs.largeSize = (value("largesize") as? NSNumber)?.doubleValue ?? 0
        let pinned = value("persistent-apps") as? [[String: Any]] ?? []
        prefs.pinnedApps = pinned.count
        prefs.pinnedOthers = (value("persistent-others") as? [Any])?.count ?? 0
        prefs.showRecents = (value("show-recents") as? NSNumber)?.boolValue ?? true
        prefs.recentApps = (value("recent-apps") as? [Any])?.count ?? 0

        let pinnedIds = Set(pinned.compactMap {
            ($0["tile-data"] as? [String: Any])?["bundle-identifier"] as? String
        })
        prefs.runningUnpinned = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular
                && $0.bundleIdentifier != "com.apple.finder"
                && !pinnedIds.contains($0.bundleIdentifier ?? "")
        }.count
        return prefs
    }
}

/// Where the Dock is on one screen, worked out without Accessibility access.
///
/// Edge and thickness come from `NSScreen.frame` vs `visibleFrame`: the Dock
/// reserves a strip at its edge while it is visible. The Dock's *length* is not
/// exposed by any public API that needs no permission. CGWindowList reports the
/// Dock as one window covering the whole screen, and the Accessibility API
/// needs the user to grant access. So the length of a bottom Dock is an
/// estimate from its icon count and size (`estimatedLength`), centred on the
/// screen, which is where the Dock always draws itself.
struct DockGeometry: Equatable {
    enum Edge: Equatable { case bottom, left, right }

    var edge: Edge
    /// Strip the Dock reserves at its edge, in points. 0 when it autohides
    /// (or is otherwise not reserving space, e.g. on another display).
    var thickness: CGFloat
    var autohide: Bool
    /// Estimated horizontal extent of a visible bottom Dock, in screen
    /// coordinates. nil for side Docks and hidden Docks.
    var span: ClosedRange<CGFloat>?

    /// A visible Dock along the bottom, the only kind Clawds stand on or beside.
    var isVisibleAtBottom: Bool { edge == .bottom && thickness > 0 }

    /// Below this, a visibleFrame inset is not a visible Dock (an autohiding
    /// Dock leaves a few points reserved).
    static let minimumVisibleThickness: CGFloat = 12

    /// How far the Dock reaches into `frame`, judged from `visibleFrame`.
    /// The menu bar takes the top, so only bottom/left/right insets count.
    static func insets(frame: CGRect, visibleFrame: CGRect) -> (bottom: CGFloat, left: CGFloat, right: CGFloat) {
        (bottom: max(0, visibleFrame.minY - frame.minY),
         left: max(0, visibleFrame.minX - frame.minX),
         right: max(0, frame.maxX - visibleFrame.maxX))
    }

    static func detect(frame: CGRect, visibleFrame: CGRect, prefs: DockPrefs) -> DockGeometry {
        let inset = insets(frame: frame, visibleFrame: visibleFrame)
        // The reserved strip is the ground truth when there is one; the
        // orientation preference decides when the Dock hides.
        let edge: Edge
        if inset.left >= minimumVisibleThickness {
            edge = .left
        } else if inset.right >= minimumVisibleThickness {
            edge = .right
        } else if inset.bottom >= minimumVisibleThickness {
            edge = .bottom
        } else {
            switch prefs.orientation {
            case "left": edge = .left
            case "right": edge = .right
            default: edge = .bottom
            }
        }
        let raw: CGFloat = switch edge {
        case .bottom: inset.bottom
        case .left: inset.left
        case .right: inset.right
        }
        let thickness = (prefs.autohide || raw < minimumVisibleThickness) ? 0 : raw

        var span: ClosedRange<CGFloat>?
        if edge == .bottom, thickness > 0 {
            let length = min(frame.width, estimatedLength(prefs: prefs, thickness: thickness))
            span = (frame.midX - length / 2)...(frame.midX + length / 2)
        }
        return DockGeometry(edge: edge, thickness: thickness, autohide: prefs.autohide, span: span)
    }

    /// Estimated length of a bottom Dock, erring long: Clawds beside the Dock
    /// would rather leave a gap than stand on an icon.
    ///
    /// Tiles: Finder + pinned apps + the recent/running section + pinned
    /// folders + Trash. Each tile is a little wider than the icon; each
    /// section separator about half a tile; the rounded ends add roughly the
    /// padding the Dock has above and below its icons. Magnification makes the
    /// hovered end grow, so its growth is added on both ends.
    static func estimatedLength(prefs: DockPrefs, thickness: CGFloat) -> CGFloat {
        let tile = prefs.tileSize
        let middle = prefs.runningUnpinned + (prefs.showRecents ? prefs.recentApps : 0)
        let tiles = 1 + prefs.pinnedApps + middle + prefs.pinnedOthers + 1
        let separators = 1 + (middle > 0 ? 1 : 0)
        let pitch = tile * 1.08
        let endPadding = max(8, thickness - tile)
        let magnified = prefs.magnification ? max(0, prefs.largeSize - tile) : 0
        return CGFloat(tiles) * pitch + CGFloat(separators) * tile * 0.5 + 2 * endPadding + 2 * magnified
    }
}

/// Where the desktop pet window goes and where in it Clawds may walk.
struct PetLayout: Equatable {
    /// Window frame in screen coordinates. Its bottom edge is the ground.
    var windowFrame: CGRect
    /// Walkable x ranges in window coordinates, left to right. Each is at least
    /// one footprint wide.
    var lanes: [ClosedRange<CGFloat>]

    /// - Parameters:
    ///   - height: window height; fits the tallest sprite.
    ///   - footprint: width of one mascot's walking box; narrower strips are dropped.
    ///   - edgeMargin: kept clear at the screen's left and right edges.
    ///   - dockGap: kept clear between the Dock's estimated ends and the strips.
    static func compute(placement: DesktopPetPlacement, screen: CGRect, dock: DockGeometry,
                        height: CGFloat, footprint: CGFloat,
                        edgeMargin: CGFloat = 8, dockGap: CGFloat = 16) -> PetLayout? {
        // A ClosedRange with its ends swapped traps, so build lanes only once they fit.
        func lane(_ from: CGFloat, _ to: CGFloat) -> ClosedRange<CGFloat>? {
            to - from >= footprint ? from...to : nil
        }
        let fullWidth = [lane(edgeMargin, screen.width - edgeMargin)].compactMap { $0 }
        // Standing on top of a visible bottom Dock, else on the screen's bottom edge.
        let along = PetLayout(
            windowFrame: CGRect(x: screen.minX, y: screen.minY + (dock.isVisibleAtBottom ? dock.thickness : 0),
                                width: screen.width, height: height),
            lanes: fullWidth)

        switch placement {
        case .off:
            return nil
        case .alongDock:
            return along
        case .besideDock:
            // Nothing to stand beside when the Dock hides or is on a side: walk the whole bottom edge.
            guard dock.isVisibleAtBottom, let span = dock.span else { return along }
            let lanes = [
                lane(edgeMargin, span.lowerBound - screen.minX - dockGap),
                lane(span.upperBound - screen.minX + dockGap, screen.width - edgeMargin),
            ].compactMap { $0 }
            // A Dock too wide to leave room either side: stand on top of it instead.
            guard !lanes.isEmpty else { return along }
            return PetLayout(
                windowFrame: CGRect(x: screen.minX, y: screen.minY, width: screen.width, height: height),
                lanes: lanes)
        }
    }

    /// The screen to use: the one whose visibleFrame shows the Dock's strip,
    /// else the primary display (index 0, the one with the menu bar).
    static func dockScreenIndex(frames: [(frame: CGRect, visible: CGRect)]) -> Int? {
        guard !frames.isEmpty else { return nil }
        var best: (index: Int, inset: CGFloat)?
        for (i, f) in frames.enumerated() {
            let inset = DockGeometry.insets(frame: f.frame, visibleFrame: f.visible)
            let biggest = max(inset.bottom, inset.left, inset.right)
            if biggest >= DockGeometry.minimumVisibleThickness, biggest > (best?.inset ?? 0) {
                best = (i, biggest)
            }
        }
        return best?.index ?? 0
    }
}
