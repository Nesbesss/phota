import Accelerate
import Foundation

/// One card on the main menu: a name, and the photos behind it.
nonisolated struct Highlight: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case everything, best, theme, videos, past }
    var kind: Kind
    var name: String
    /// The nicest ones, for on the card, and then everything behind it, best first. They're keys, so a card survives a restart.
    var cover: [Key] = [], all: [Key] = []
}

/// Picks what's worth seeing again.
nonisolated struct Highlights: Sendable {
    struct Picked: Codable, Sendable {
        var cards: [Highlight] = []
        /// Things you could ask for that are really there.
        var tips: [String] = []
    }

    /// Newest first.
    let order: [Int]
    let items: [Item]
    let memory: Memory
    let themes: Themes?
    /// Reads a photo and says how beautiful it is.
    let judge: @Sendable (Item) async -> Float?

    private struct Found { var theme: Int, members: [(n: Int, score: Float)], value: Float = 0 }

    /// `turn` makes the choice a little different every time, and `most` is how many cards fit.
    @concurrent func pick(most: Int, turn: Int, now: Date = .now) async -> Picked {
        let keys = order.map { items[$0].key }
        // The first card doesn't need a list. It's simply everything.
        var cards: [Highlight] = [Highlight(kind: .everything, name: "everything")]
        let found = findThemes(keys), nice = await beautiful(found, keys)
        var onCard: Set<Int> = []
        /// The most beautiful of the first `sure` are on the card, and never one that's on another card too.
        func card(_ kind: Highlight.Kind, _ name: String, _ all: [Int], sure: Int) -> Highlight {
            let free = all.prefix(sure).filter { !onCard.contains($0) }, cover = (free.isEmpty ? Array(all.prefix(sure)) : free).sorted { nice[$0] ?? -0.4 > nice[$1] ?? -0.4 }.prefix(8)
            onCard.formUnion(cover)
            return Highlight(kind: kind, name: name, cover: cover.map { keys[$0] }, all: all.map { keys[$0] })
        }

        let best = nice.filter { $0.value > 0.3 }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(120).map(\.key)
        if best.count >= 8 {
            // Something else on top every time.
            let first = best.prefix(40).sorted { seeded(turn, Double($0) * 0.37) < seeded(turn, Double($1) * 0.37) }
            cards.append(card(.best, "best shots", first + best.dropFirst(40), sure: 8))
        }
        if let past = past(now, nice) { cards.append(card(.past, past.name, past.all, sure: 60)) }

        let videos = order.indices.filter { items[order[$0]].isVideo }
        let room = most - cards.count - (videos.count >= 3 ? 1 : 0)
        var taken: Set<Int> = [], picked = 0
        let ranked = found.map { f in
            var f = f
            let sure = f.members.prefix(12).reduce(0) { $0 + $1.score } / Float(min(12, f.members.count)), looks = f.members.prefix(12).compactMap { nice[$0.n] }
            let pretty = looks.isEmpty ? 0 : looks.reduce(0, +) / Float(looks.count)
            f.value = Theme.all[f.theme].joy * sure * (1 + 0.5 * pretty) * min(1, 0.6 + Float(f.members.count) / 60) * Float(0.75 + 0.5 * seeded(turn, Double(f.theme) + 0.5))
            return f
        }.sorted { $0.value > $1.value }
        for f in ranked where picked < room && Theme.all[f.theme].joy > 0.3 {
            // Two cards with the same photos would be boring.
            let first = f.members.prefix(40).map(\.n)
            guard first.count(where: taken.contains) * 4 < first.count else { continue }
            cards.append(card(.theme, Theme.all[f.theme].name, f.members.map(\.n), sure: max(8, min(24, f.members.count / 4))))
            taken.formUnion(f.members.prefix(80).map(\.n))
            picked += 1
        }
        if videos.count >= 3 { cards.append(card(.videos, "videos", videos, sure: 30)) }
        return Picked(cards: cards, tips: ranked.filter { Theme.all[$0.theme].joy > 0.3 && $0.members.count > 7 }.prefix(12).map { Theme.all[$0.theme].look })
    }

    /// Which photos belong to which theme.
    private func findThemes(_ keys: [Key]) -> [Found] {
        guard let themes, !keys.isEmpty else { return [] }
        let count = themes.looks.count, scores = memory.compare(keys, with: themes.looks)
        return themes.looks.indices.compactMap { t in
            let mine = keys.indices.map { scores[$0 * count + t] }, cut = max(0.062, Search.cut(mine))
            // It only counts if hardly any other word fits the photo better.
            let members = keys.indices.filter { n in mine[n] >= cut && (0..<count).count(where: { scores[n * count + $0] > mine[n] }) < 3 }
            return members.count < 6 ? nil : Found(theme: t, members: members.map { ($0, mine[$0]) }.sorted { $0.1 > $1.1 })
        }
    }

    /// Judging takes a moment, so only photos with a chance to end up on a card are judged. And each of them only once.
    private func beautiful(_ found: [Found], _ keys: [Key]) async -> [Int: Float] {
        var list: [Int] = [], known: Set<Int> = []
        for f in found.sorted(by: { Theme.all[$0.theme].joy > Theme.all[$1.theme].joy }) where Theme.all[f.theme].joy > 0.3 && list.count < 480 {
            for m in f.members.prefix(24) where !items[order[m.n]].isVideo && known.insert(m.n).inserted { list.append(m.n) }
        }
        var result: [Int: Float] = [:]
        await withTaskGroup(of: (Int, Float?).self) { group in
            var rest = list.makeIterator()
            func next() {
                while let n = rest.next() {
                    if let old = memory.beauty(keys[n]) { result[n] = old; continue }
                    let item = items[order[n]]
                    group.addTask { (n, await judge(item)) }
                    return
                }
            }
            for _ in 0..<6 { next() }
            for await (n, beauty) in group {
                result[n] = beauty ?? -1
                memory.judge(keys[n], beauty ?? -1)
                next()
            }
        }
        return result
    }

    /// Around this day, in an earlier year.
    private func past(_ now: Date, _ nice: [Int: Float], calendar: Calendar = .current) -> (name: String, all: [Int])? {
        for back in 1...12 {
            guard let day = calendar.date(byAdding: .year, value: -back, to: now)?.timeIntervalSinceReferenceDate else { continue }
            let near = order.indices.filter { n in let i = items[order[n]]; return abs(i.date - day) < 12 * 86400 && !i.isScreenshot && !i.isVideo && min(i.width, i.height) >= 700 && (nice[n] ?? 0) > -0.5 }
            if near.count >= 8 { return (back == 1 ? "a year ago" : "\(back) years ago", near) }
        }
        return nil
    }
}
