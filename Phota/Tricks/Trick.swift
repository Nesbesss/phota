import Foundation

/// Something you taught the frog. You showed it once, or told it, and from then on you only have to say its name.
nonisolated struct Trick: Codable, Equatable, Identifiable, Sendable {
    var id: Int, name: String
    /// What it does, for you to read. And how exactly, the way the frog wrote it down for itself.
    var steps: [String], how: String
    /// What's different every time, so it has to ask or work that out.
    var asks: [String] = []
    /// Pages it goes to. You said yes to those when you taught it.
    var links: [String] = []
    var made: Date, count = 0, last: Date?

    static let most = 30, longest = (name: 40, step: 90, how: 6000)

    struct Trouble: Error { var words: String }

    /// What the frog wrote down. Whatever isn't right, it says all of it at once.
    init(_ j: JSON, id: Int, now: Date = .now) throws(Trouble) {
        var wrong: [String] = []
        func line(_ s: String?) -> String { (s ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        self.id = id; made = now
        name = Trick.tidy(line(j["name"].text))
        steps = j["steps"].list.compactMap(\.text).map { line($0) }.filter { !$0.isEmpty }
        how = (j["how"].text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        asks = Array(j["asks"].list.compactMap(\.text).map { line($0) }.filter { !$0.isEmpty }.prefix(6))
        if name.isEmpty { wrong.append("name is missing") } else if name.count > Trick.longest.name { wrong.append("name is too long: at most \(Trick.longest.name) letters") }
        if steps.isEmpty { wrong.append("steps is empty: say in a few short lines what the trick does, so they can check it") }
        if steps.count > 10 { wrong.append("at most 10 steps. Take some together") }
        if let long = steps.first(where: { $0.count > Trick.longest.step }) { wrong.append("this step is too long, at most \(Trick.longest.step) letters: \(long.prefix(40))...") }
        if how.count < 20 { wrong.append("how is too short. Next time you won't remember any of this, so write down everything you need") }
        if how.count > Trick.longest.how { wrong.append("how is \(how.count) letters, and \(Trick.longest.how) is the most") }
        if Redact.hasKey(in: how) || Redact.hasPassword(in: how) { wrong.append("there's a password or a key in how. Leave it out: that part is always theirs") }
        links = Manners.links(in: how)
        if !wrong.isEmpty { throw Trouble(words: wrong.joined(separator: "\n")) }
    }

    /// Without marks around it: "the friday thing".
    static func tidy(_ s: String) -> String { s.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " \"'“”‘’.,!?:;")) }

    /// When you last asked for it, in a few words.
    func age(now: Date) -> String {
        let many = "\(steps.count) \(steps.count == 1 ? "step" : "steps")"
        guard let last else { return many + ", brand new" }
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: last), to: Calendar.current.startOfDay(for: now)).day ?? 0
        return many + ", last done " + (days <= 0 ? "today" : days == 1 ? "yesterday" : days < 14 ? "\(days) days ago" : "on " + last.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "en"))).lowercased())
    }
}

/// Everything you taught it. A plain file on this Mac, next to the notebook.
final class Tricks {
    private struct File: Codable { var next = 1, tricks: [Trick] = [] }
    private(set) var all: [Trick] = []
    private var next = 1
    private let url: URL
    /// Something was learned or forgotten.
    var onChange: () -> Void = {}

    init(folder: URL) {
        url = folder.appending(path: "tricks.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let d = try? Data(contentsOf: url), let f = try? decoder.decode(File.self, from: d) { all = f.tricks; next = f.next }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(File(next: next, tricks: all)) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? data.write(to: url, options: .atomic)
        // Only for you.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    var nextID: Int { next }
    func trick(_ id: Int) -> Trick? { all.first { $0.id == id } }

    /// A new one goes on top. A better version keeps its place, and how often you used it.
    func add(_ t: Trick, replacing old: Int? = nil) {
        if let old, let n = all.firstIndex(where: { $0.id == old }) {
            var t = t
            (t.id, t.made, t.count, t.last) = (old, all[n].made, all[n].count, all[n].last)
            all[n] = t
        } else { all.insert(t, at: 0); next = max(next, t.id) + 1 }
        save(); onChange()
    }

    @discardableResult
    func forget(_ id: Int) -> Bool {
        guard let n = all.firstIndex(where: { $0.id == id }) else { return false }
        all.remove(at: n)
        save(); onChange()
        return true
    }

    func did(_ id: Int) { if let n = all.firstIndex(where: { $0.id == id }) { all[n].count += 1; all[n].last = .now; save() } }
    func clear() { all = []; save(); onChange() }

    // MARK: Which one do you mean?

    /// Words that don't say which trick it is.
    private static let polite: Set<String> = ["hey", "hi", "froggy", "frog", "please", "ok", "okay", "so", "and", "now", "can", "could", "would", "will", "you", "lets", "let's", "time", "to", "for", "go", "just", "kun", "kan", "je", "even", "nu", "alsjeblieft", "graag", "hoi"]
    private static let doing: Set<String> = ["do", "run", "start", "perform", "repeat", "redo", "begin", "doe", "start", "herhaal", "draai"]
    private static let small: Set<String> = ["the", "my", "a", "an", "that", "this", "de", "het", "een", "mijn", "dat", "die", "dit", "trick", "thing", "routine", "truc", "ding", "again", "weer", "opnieuw"]

    private static func words(_ s: String) -> [String] {
        s.lowercased().replacingOccurrences(of: "’", with: "'").split { !($0.isLetter || $0.isNumber || $0 == "'") }.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }.filter { !$0.isEmpty }
    }

    /// "Do the friday thing", or only its name. And whatever you say after that is for this time: "do the friday thing for last week".
    func called(_ said: String) -> (trick: Trick, rest: String)? {
        guard !all.isEmpty, said.count < 400 else { return nil }
        var mine = ArraySlice(Tricks.words(said)), hasVerb = false
        // "Start" can be what you want it to do, or how the name begins: "start my day".
        var ways = [(mine, false)]
        while let w = mine.first {
            if Tricks.doing.contains(w) { hasVerb = true } else if !(Tricks.polite.contains(w) && !hasVerb) { break }
            mine.removeFirst()
            ways.append((mine, hasVerb))
        }
        var best: (trick: Trick, rest: String, many: Int)?
        for t in all { for (mine, hasVerb) in ways {
            let name = Tricks.words(t.name), key = name.filter { !Tricks.small.contains($0) }, whole = key.isEmpty ? name : key
            // Its name, word for word, with or without the small ones.
            var left = whole[...], used = 0
            for w in mine {
                if left.isEmpty { guard Tricks.small.contains(w) || ["please", "now", "alsjeblieft", "nu"].contains(w) else { break } } else if left.first == w { left.removeFirst() } else if !Tricks.small.contains(w) { break }
                used += 1
            }
            guard left.isEmpty, !whole.isEmpty else { continue }
            let rest = mine.dropFirst(used).joined(separator: " ")
            // Only a name has to be all of it, and a single word could be anything: "beach" is about photos.
            guard hasVerb || rest.isEmpty && (name.count > 1 && mine.count > 1) else { continue }
            if whole.count > best?.many ?? 0 { best = (t, rest, whole.count) }
        } }
        return best.map { ($0.trick, $0.rest) }
    }

    // MARK: Teaching

    /// "Watch me", "let me show you something", "i'll teach you the friday thing". Gives you the name, if you said one. Nil if it's
    /// something else, or if you're telling it instead of showing it.
    static func isShowing(_ said: String) -> String? {
        let plain = words(said).joined(separator: " ")
        // "Let me show you a photo" is something else.
        if words(said).contains(where: ["photo", "photos", "picture", "pictures", "video", "videos", "screenshot", "image", "images", "card", "game", "file", "foto", "foto's", "filmpje", "kaart", "bestand"].contains) { return nil }
        if let m = plain.wholeMatch(of: #/(?:ok |okay |hey |hi |froggy |now |so |please |can you |could you )*(?:just )?(?:watch|look at) (?:me|this|what i do|how i do (?:this|it|that))(?: do (?:this|it|something))?(?: now| please)?/#) { _ = m; return "" }
        if plain.wholeMatch(of: #/(?:ok |oke |hey |froggy |nu )*(?:kijk|let) (?:maar |even |eens |nu )*(?:mee|op|(?:naar )?wat ik doe|hoe ik (?:dit|het|dat) doe)(?: froggy)?/#) != nil { return "" }
        if let m = plain.wholeMatch(of: #/(?:ok |okay |hey |hi |froggy |so )*(?:let me|i'll|i will|i want to|i wanna|i'd like to|can i|i can|i'm going to|gonna) (?:teach|show|learn) you (?:how (?:i|to) do )?(.+)/#), words(said).count < 14 { return name(String(m.1)) }
        if let m = plain.wholeMatch(of: #/(?:ok |hey |froggy )*(?:ik (?:laat|leer|wil|ga|zal)(?: het je| je)?|laat me(?: je)?) (.+?)(?: laten)?(?: zien| leren)?/#), plain.hasSuffix("zien") || plain.contains(" leer") || plain.hasSuffix("leren"), words(said).count < 14 { return name(String(m.1)) }
        if plain.wholeMatch(of: #/(?:please |can you |could you |froggy )*(?:learn|teach you|show you|leer) (?:a|another|one more|this|new|een|nog een|deze) ?(?:new |nieuwe |another )?(?:trick|thing|truc|kunstje)/#) != nil { return "" }
        return nil
    }

    /// "The friday thing" is a name. "A trick" and "something" aren't.
    private static func name(_ s: String) -> String {
        let w = words(s)
        guard let first = w.first, w.count <= 6, ["the", "my", "de", "het", "mijn"].contains(first), w.count > 1, !["trick", "thing", "truc", "way"].contains(w[1]) || w.count > 2 else { return "" }
        return s
    }

    /// "My tricks", "what tricks do you know".
    static func isPage(_ said: String) -> Bool {
        words(said).joined(separator: " ").wholeMatch(of: #/(?:froggy )?(?:(?:show|open|see|list|what are)(?: me)? )?(?:(?:my|your|the|all your|all my|mijn|jouw|je) )?(?:tricks|trucs|kunstjes)|(?:what|which|welke) (?:tricks|trucs|kunstjes) (?:do you know|can you do|did i teach you|ken je|kun je)/#) != nil
    }

    /// 6 for "the friday thing". 1 is sunday, like in the calendar.
    static func weekday(in name: String) -> Int? {
        let days = [["sunday", "sundays", "zondag"], ["monday", "mondays", "maandag"], ["tuesday", "tuesdays", "dinsdag"], ["wednesday", "wednesdays", "woensdag"], ["thursday", "thursdays", "donderdag"], ["friday", "fridays", "vrijdag"], ["saturday", "saturdays", "zaterdag"]], mine = Set(words(name))
        return days.firstIndex { !mine.isDisjoint(with: $0) }.map { $0 + 1 }
    }

    /// For the frog's own head: what it can do.
    var told: String { all.isEmpty ? "none yet" : all.map { "\($0.id) \"\($0.name)\"" }.joined(separator: ", ") }
}
