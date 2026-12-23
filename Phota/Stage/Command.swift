import Foundation

/// Things you can say that nobody has to think about: the frog simply does them. So they work without Claude, and right away.
nonisolated enum Command: Equatable, Sendable {
    case update, focus(Int), wakeUp, cleanUp, memories, game(String), games, today, booth

    init?(_ said: String) {
        let s = said.lowercased().split { !($0.isLetter || $0.isNumber || $0 == "'") }.joined(separator: " ")
        func whole(_ r: some RegexComponent) -> Bool { s.wholeMatch(of: r) != nil }
        // Politeness around it doesn't change what you want.
        let core = s.replacing(#/^(?:(?:hey|hi|ok|okay|froggy|phota|please|can you|could you|will you|let's|lets|i want to|i wanna|kun je|wil je|ik wil) )+/#, with: "").replacing(#/ (?:please|now|for me|froggy|alsjeblieft|nu)$/#, with: "")
        func plain(_ r: some RegexComponent) -> Bool { core.wholeMatch(of: r) != nil }

        if plain(#/(?:update(?: (?:yourself|phota|froggy|you|yourself to the new version))?|check for updates?|(?:look for|is there|are there|get|install) (?:an? |any |the )?(?:updates?|new version|newer version|new you|new phota)(?: of (?:you|phota|yourself))?|new version|werk jezelf bij|zoek naar updates?)/#) { self = .update; return }
        if plain(#/(?:stop|end|quit|cancel|pause|klaar met|stop met) (?:the |my )?(?:focus|focusing|focussing|focus time|pomodoro|nap|napping|sleeping|focussen)|wake up|word wakker/#) { self = .wakeUp; return }
        if let m = core.wholeMatch(of: #/(?:(?:help me |start |begin |do |set |time to |help me to )?(?:a |an )?(?:focus|focusing|pomodoro|focussen|focus time|focus session)(?: time| session| timer)?(?: with me)?|(?:start |do |set )?(?:a |an )?(?<early>\d{1,3}|half an hour|an hour|half uur|een uur) ?(?:m|min|mins|minutes?|minuten|minuut|hours?|uur)?(?: of)? (?:focus|focus time|focus session|pomodoro))(?: (?:for |voor |of )?(?:(?<late>\d{1,3}|half an hour|an hour|half hour|one hour|two hours|half uur|een uur) ?(?<unit>m|min|mins|minutes?|minuten|minuut|h|hours?|uur)?))?/#) {
            let words = String(m.late ?? m.early ?? ""), unit = String(m.unit ?? "")
            let n = Int(words) ?? (words.contains("half") ? 30 : words.contains("two") ? 120 : words.contains("hour") || words.contains("uur") ? 60 : 25)
            self = .focus(max(1, min(180, Int(words) != nil && ["h", "hour", "hours", "uur"].contains(unit) ? n * 60 : n))); return
        }
        if plain(#/(?:(?:clean(?: ?up)?|tidy(?: up)?|declutter|sort out|ruim) (?:up )?(?:my |the |all |all my |mijn )?(?:photos?|pictures?|photo library|library|camera roll|foto's|fotos)(?: up| op)?|(?:find|show|show me|delete|remove|throw away|eat|look for|any|zoek)(?: me)? (?:my |the |all |all my |all the |some )?(?:doubles?|duplicates?|double photos?|duplicate photos?|double pictures|blurry ones|blurry and double photos|doubles and blurry (?:ones|photos|shots)|dubbele(?: foto's)?)(?: photos?| pictures?)?|eat my (?:bad|blurry) photos)/#) { self = .cleanUp; return }
        if plain(#/(?:show(?: me)? |see )?(?:my |the |a |some )?(?:memories|memory|throwbacks?|herinneringen)|(?:what happened )?(?:on )?this day(?: (?:last year|years ago|in the past|in my photos))?|(?:a |one |\d+ )?years? ago today/#) { self = .memories; return }
        if plain(#/(?:show(?: me)? |make(?: me)? |give me |put )?(?:a |my |the |an )?(?:day|calendar|agenda|schedule|calendar card|agenda card|day card|kalender|dag)(?: card| widget)?(?: (?:on a card|for today|today))?|what's (?:on )?(?:my )?(?:day|today|calendar)(?: like| look like)?|what's on today|what do i have today|wat staat er vandaag/#), !["day", "the day", "a day", "calendar", "a calendar", "the calendar", "dag", "agenda", "schedule", "kalender"].contains(core) { self = .today; return }
        if plain(#/(?:open |start |use )?(?:the |a )?(?:photo ?booth|pixel booth)|(?:make|turn) (?:a |my |this )?(?:photo|picture)s? (?:into |to )?(?:pixels?|pixel art)/#) { self = .booth; return }
        if let m = core.wholeMatch(of: #/(?:(?:make|give|build|get)(?: me| us)? |play |start |maak |speel )(?:a |an |the |some |een )?(?:game of |round of |potje )?(?<game>snake|bricks|breakout|arkanoid|brick breaker|hop|flappy frog|flappy bird|flappy|flies|catch flies|fly game)(?: game| card)?/#) {
            let g = String(m.game)
            self = .game(["breakout": "bricks", "arkanoid": "bricks", "brick breaker": "bricks", "flappy frog": "hop", "flappy bird": "hop", "flappy": "hop", "catch flies": "flies", "fly game": "flies"][g] ?? g); return
        }
        if plain(#/(?:(?:play|start|show me|give me|speel) )(?:a |some |your |the |een )?(?:games?|spelletjes?)|(?:what |which )games (?:do you have|can i play|are there)|games|i'm bored|ik verveel me/#) { self = .games; return }
        return nil
    }

    /// What it says it'll do, before you press return.
    var promise: String {
        switch self {
        case .update: "look for a new me"
        case .focus(let n): "focus, \(Command.time(n))"
        case .wakeUp: "wake up"
        case .cleanUp: "find doubles and blurry ones"
        case .memories: "this day, back then"
        case .game(let g): "play \(g)"
        case .games: "my games"
        case .today: "your day on a card"
        case .booth: "photo booth"
        }
    }

    static func time(_ minutes: Int) -> String { minutes % 60 == 0 ? (minutes == 60 ? "an hour" : "\(minutes / 60) hours") : "\(minutes) minutes" }
}
