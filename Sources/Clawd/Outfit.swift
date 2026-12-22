import Foundation

/// Something Clawd wears on top of his sprites for a season.
enum Outfit: String, CaseIterable {
    /// A Santa hat, from December 1 to January 6.
    case santaHat

    /// The outfit in season on `date`, if any.
    static func inSeason(on date: Date, calendar: Calendar = .current) -> Outfit? {
        let parts = calendar.dateComponents([.month, .day], from: date)
        guard let month = parts.month, let day = parts.day else { return nil }
        if month == 12 || (month == 1 && day <= 6) { return .santaHat }
        return nil
    }

    /// What Clawd wears now: `CLAWD_OUTFIT` (an outfit name, or `none`) when
    /// set, for trying outfits out of season; otherwise the season's outfit,
    /// unless the user turned Seasonal Clawds off.
    static func current(date: Date = Date(),
                        environment: [String: String] = ProcessInfo.processInfo.environment,
                        enabled: Bool = Preferences.seasonalOutfits) -> Outfit? {
        if let forced = environment["CLAWD_OUTFIT"] { return Outfit(rawValue: forced) }
        return enabled ? inSeason(on: date) : nil
    }

    /// Posted when the outfit setting changes, so stages re-dress their Clawds.
    static let didChange = Notification.Name("dev.bhavya.clawd-touchbar.outfitDidChange")
}

extension Preferences {
    private static let seasonalOutfitsKey = "seasonalOutfits"

    /// Whether Clawds dress up for the season (on by default).
    static var seasonalOutfits: Bool {
        get { UserDefaults.standard.object(forKey: seasonalOutfitsKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: seasonalOutfitsKey)
            NotificationCenter.default.post(name: Outfit.didChange, object: nil)
        }
    }
}
