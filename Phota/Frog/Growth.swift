import Foundation

/// It starts as a tadpole, and grows with everything you do together.
enum Growth {
    enum Age: Int, CaseIterable { case tadpole, legs, little, grown
        /// How many points it takes to get there.
        var from: Int { [0, 10, 45, 120][rawValue] }
    }
    /// What counts, for how much, and how often on one day.
    enum Deed: String, CaseIterable {
        case arrived, day, asked, searched, opened, listened, kept, played, focused, learned, tidied, pixeled
        var worth: (points: Int, most: Int) {
            switch self {
            case .arrived: (10, 1); case .day: (10, 1); case .asked: (3, 6); case .searched: (1, 8); case .opened: (1, 8); case .listened: (1, 5)
            case .kept: (4, 3); case .played: (3, 3); case .focused: (6, 4); case .learned: (8, 2); case .tidied: (6, 1); case .pixeled: (3, 3)
            }
        }
    }

    private(set) static var points = Kept.store.integer(forKey: "growth")
    private static var today: [String: Int] = (Kept.store.dictionary(forKey: "growth.today") as? [String: Int]) ?? [:]

    /// Whoever used Phota before there were tadpoles has raised theirs already.
    static func begin(isKnown: Bool) {
        guard Kept.store.object(forKey: "growth") != nil else {
            points = isKnown ? Age.grown.from : 0
            Kept.store.set(points, forKey: "growth")
            // Its very first day doesn't count. First it has to come out of the water.
            did(.day); points = isKnown ? Age.grown.from : 0
            return Kept.store.set(points, forKey: "growth")
        }
        did(.day)
    }

    static func did(_ d: Deed) {
        let day = Calendar.current.dateComponents([.year, .dayOfYear], from: .now), stamp = (day.year ?? 0) * 1000 + (day.dayOfYear ?? 0)
        if today["stamp"] != stamp { today = ["stamp": stamp] }
        guard age != .grown, today[d.rawValue, default: 0] < d.worth.most else { return }
        today[d.rawValue, default: 0] += 1
        points += d.worth.points
        Kept.store.set(points, forKey: "growth"); Kept.store.set(today, forKey: "growth.today")
    }

    static var age: Age { Age.allCases.last { points >= $0.from } ?? .tadpole }
    /// How you see it: as old as it is, or as old as you want it to be.
    static var shown: Age { switch Looks.now.age { case .growing: age; case .tadpole: .tadpole; case .little: .little; case .grown: .grown } }

    /// What it says when it has grown.
    static func words(_ a: Age) -> String { switch a { case .tadpole: "i'm tiny again!"; case .legs: "look! i've got legs!"; case .little: "i'm a real frog now. nearly"; case .grown: "all grown up. thanks to you" } }
}
