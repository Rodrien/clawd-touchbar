import Foundation

/// Something Clawd wears on top of his sprites for a season. The raw values
/// are the names `CLAWD_OUTFIT` takes.
enum Outfit: String, CaseIterable {
    case santaHat
    /// Valentine's Day.
    case heart
    /// St. Patrick's Day.
    case topHat
    /// Clawd's birthday: this repository's first commit, May 30, 2026.
    case partyHat
    /// Halloween.
    case witchHat

    /// A stretch of days every year, both ends included. One that ends
    /// before it starts runs over New Year.
    struct Season: Equatable {
        struct Day: Comparable {
            var month: Int
            var day: Int

            static func < (a: Day, b: Day) -> Bool { (a.month, a.day) < (b.month, b.day) }
        }

        var first: Day
        var last: Day

        init(_ first: (month: Int, day: Int), _ last: (month: Int, day: Int)) {
            self.first = Day(month: first.month, day: first.day)
            self.last = Day(month: last.month, day: last.day)
        }

        func contains(_ day: Day) -> Bool {
            first <= last ? first <= day && day <= last : first <= day || day <= last
        }
    }

    /// When it's worn. No two overlap.
    var season: Season {
        switch self {
        case .santaHat: return Season((12, 1), (1, 6))
        case .heart: return Season((2, 10), (2, 14))
        case .topHat: return Season((3, 15), (3, 17))
        case .partyHat: return Season((5, 30), (5, 31))
        case .witchHat: return Season((10, 24), (10, 31))
        }
    }

    var hat: Hat {
        switch self {
        case .santaHat: return .santa
        case .heart: return .heart
        case .topHat: return .top
        case .partyHat: return .party
        case .witchHat: return .witch
        }
    }

    /// The seasons' calendar, whichever one the user's Mac displays.
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    /// The outfit in season on `date`, if any.
    static func inSeason(on date: Date, calendar: Calendar = Outfit.calendar) -> Outfit? {
        let parts = calendar.dateComponents([.month, .day], from: date)
        guard let month = parts.month, let day = parts.day else { return nil }
        return allCases.first { $0.season.contains(Season.Day(month: month, day: day)) }
    }

    /// The next outfit to come into season after `date`, not counting one
    /// already worn on it.
    static func next(after date: Date, calendar: Calendar = Outfit.calendar) -> Outfit? {
        let now = inSeason(on: date, calendar: calendar)
        return (1...366).lazy
            .compactMap { calendar.date(byAdding: .day, value: $0, to: date) }
            .compactMap { inSeason(on: $0, calendar: calendar) }
            .first { $0 != now }
    }

    /// What the Clawd called `id` wears now: `CLAWD_OUTFIT` (an outfit name,
    /// or `none`) when set, for trying outfits out of season; nothing if the
    /// user turned Seasonal Clawds off; one of his own from the mix if they
    /// asked for that; otherwise the season's outfit.
    static func current(for id: String? = nil, date: Date = Date(),
                        environment: [String: String] = ProcessInfo.processInfo.environment,
                        enabled: Bool = Preferences.seasonalOutfits,
                        mixed: Bool = Preferences.mixedOutfits, mix: OutfitMix = .shared) -> Outfit? {
        if let forced = environment["CLAWD_OUTFIT"] { return Outfit(rawValue: forced) }
        guard enabled else { return nil }
        if mixed, let id { return mix.outfit(for: id) }
        return inSeason(on: date)
    }

    /// Posted when the outfit setting changes, so stages re-dress their Clawds.
    static let didChange = Notification.Name("dev.bhavya.clawd-touchbar.outfitDidChange")
}

/// A random outfit for each Clawd, whatever the date. He keeps it, on every
/// stage and through every sprite, until the app quits or the mix is dealt
/// again. Outfits are dealt like cards, all of them before any comes up twice,
/// so a handful of Clawds don't end up in the same hat. Main thread only, like
/// the stages.
final class OutfitMix {
    static let shared = OutfitMix()

    private var dealt: [String: Outfit] = [:]
    private var deck: [Outfit] = []

    func outfit(for id: String) -> Outfit {
        if let outfit = dealt[id] { return outfit }
        if deck.isEmpty { deck = Outfit.allCases.shuffled() }
        let outfit = deck.removeLast()
        dealt[id] = outfit
        return outfit
    }

    /// Everyone gets a new outfit the next time they ask.
    func dealAgain() {
        dealt = [:]
        deck = []
    }
}

// MARK: - In words, for Settings

extension Outfit {
    var singular: String {
        switch self {
        case .santaHat: return "a Santa hat"
        case .heart: return "a heart"
        case .topHat: return "a green top hat"
        case .partyHat: return "a party hat"
        case .witchHat: return "a witch hat"
        }
    }

    var plural: String {
        switch self {
        case .santaHat: return "Santa hats"
        case .heart: return "hearts"
        case .topHat: return "green top hats"
        case .partyHat: return "party hats"
        case .witchHat: return "witch hats"
        }
    }

    var occasion: String {
        switch self {
        case .santaHat: return "the holidays"
        case .heart: return "Valentine's Day"
        case .topHat: return "St. Patrick's Day"
        case .partyHat: return "Clawd's birthday"
        case .witchHat: return "Halloween"
        }
    }
}

extension Outfit.Season.Day {
    /// "January 6", in English like the rest of the app.
    var name: String {
        let months = ["January", "February", "March", "April", "May", "June", "July",
                      "August", "September", "October", "November", "December"]
        return "\(months[month - 1]) \(day)"
    }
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

    private static let mixedOutfitsKey = "mixedOutfits"

    /// Whether each Clawd wears a random outfit all year instead of the
    /// season's (off by default). Only counts while `seasonalOutfits` is on.
    /// Turning it on deals a new mix.
    static var mixedOutfits: Bool {
        get { UserDefaults.standard.bool(forKey: mixedOutfitsKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: mixedOutfitsKey)
            if newValue { OutfitMix.shared.dealAgain() }
            NotificationCenter.default.post(name: Outfit.didChange, object: nil)
        }
    }
}
