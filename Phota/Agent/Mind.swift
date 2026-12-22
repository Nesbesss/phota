import Foundation

/// Which Claude the frog thinks with, and how hard. You choose that yourself: once for when it uses your mouse and
/// keyboard, and once for everything else.
nonisolated struct Mind: Equatable, Sendable {
    enum Use: String, CaseIterable, Sendable { case rest, hands }
    enum Model: String, CaseIterable, Sendable {
        case fable = "claude-fable-5-2", opus = "claude-opus-5-6", sonnet = "claude-sonnet-5-6", haiku = "claude-haiku-5-5"
        var name: String { switch self { case .fable: "fable 5.2"; case .opus: "opus 5.6"; case .sonnet: "sonnet 5.6"; case .haiku: "haiku 5.5" } }
        var about: String { switch self { case .fable: "for the hardest things"; case .opus: "good at almost everything"; case .sonnet: "for simpler things"; case .haiku: "the fastest" } }
    }
    enum Effort: String, CaseIterable, Sendable {
        case low, medium, high, xhigh, max
        var about: String { switch self { case .low: "quick answers"; case .medium: "a good balance"; case .high: "takes its time"; case .xhigh: "thinks for long"; case .max: "as long as it takes" } }
    }

    var model = Model.opus, effort = Effort.medium

    /// The way Claude Code wants to hear it when it starts.
    var arguments: [String] { ["--model", model.rawValue, "--effort", effort.rawValue] }

    @MainActor static subscript(use: Use) -> Mind {
        get {
            var m = Mind()
            if let v = Kept.store.string(forKey: "mind.\(use.rawValue).model").flatMap(Model.init) { m.model = v }
            if let v = Kept.store.string(forKey: "mind.\(use.rawValue).effort").flatMap(Effort.init) { m.effort = v }
            return m
        }
        set {
            Kept.store.set(newValue.model.rawValue, forKey: "mind.\(use.rawValue).model")
            Kept.store.set(newValue.effort.rawValue, forKey: "mind.\(use.rawValue).effort")
        }
    }

    /// "Settings", "change your model", "which model are you". Not "open settings": then you probably mean the ones of your Mac.
    static func isPage(_ said: String) -> Bool {
        let plain = said.lowercased().split { !($0.isLetter || $0.isNumber) }.joined(separator: " ")
        return plain.wholeMatch(of: #/(?:froggy |phota )?(?:(?:show me|show|change|see) (?:my |your |the |froggy |phota )|open (?:your |froggy |phota )|(?:my|your|froggy|phota) )?(?:settings|preferences|instellingen|voorkeuren)|(?:show|change) settings/#) != nil
            || plain.wholeMatch(of: #/(?:can i |i want to |please )?(?:change|switch|pick|choose|set|verander|wissel|kies)(?: (?:the|your|my|a|another|je|het|een|ander))* (?:claude )?(?:model|effort|model and effort|model en effort)(?: please)?/#) != nil
            || plain.wholeMatch(of: #/(?:can i |i want to |please )?(?:change|pick|choose|set|customize|verander|wissel|kies)(?: (?:the|your|my|a|another|je|jouw|mijn|de|het|een|andere?))* (?:background|colou?r|skin|outfit|looks?|achtergrond|kleur|uiterlijk)(?: please)?/#) != nil
            || plain.wholeMatch(of: #/(?:what|which|welk) (?:claude )?(?:model|effort) (?:are you|do you use|are you using|is this|ben je|gebruik je)(?: on| now)?/#) != nil
    }
}
