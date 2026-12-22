import Accelerate
import Foundation

/// Finds what you ask for among everything there is. It looks at what's in the photos, and at their names, dates and kinds.
nonisolated struct Search: Sendable {
    /// Newest first.
    private let order: [Int]
    private let items: [Item], keys: [Key]
    private let brain: Brain, memory: Memory
    /// Taken off every question, so photos that look a bit like everything don't always win.
    private let usual: [Float]
    /// The words in every name and in the folder it's in, with a space in front of each.
    private var text: [UInt8] = [], ends: [Int] = [0]

    init(_ order: [Int], in items: [Item], brain: Brain, memory: Memory, usual: [Float]) {
        self.order = order; self.items = items; self.brain = brain; self.memory = memory; self.usual = usual
        keys = order.map { items[$0].key }
        for i in order {
            let parts = items[i].path?.split(separator: "/").suffix(2).joined(separator: " ") ?? items[i].name
            var last: Character = " ", line = " "
            for c in parts.lowercased().precomposedStringWithCanonicalMapping {
                let next = c.isLetter || c.isNumber ? c : " "
                // "holiday2023" is two words, and so is "my_dog".
                if next != " ", last != " ", last.isNumber != next.isNumber { line.append(" ") }
                if next != " " || last != " " { line.append(next) }
                last = next
            }
            text += Array(line.utf8)
            ends.append(text.count)
        }
    }

    /// The best answers first.
    @concurrent func callAsFunction(_ sentence: String) async -> [Int] {
        let question = Question(sentence)
        let allowed = question.hasFilter ? order.indices.filter { question.allows(items[order[$0]]) } : Array(order.indices)
        guard !question.about.isEmpty, !allowed.isEmpty else { return allowed.map { order[$0] } }
        let named = named(question.about)
        guard let about = await brain.read(question.about) else { return allowed.filter { named[$0] }.map { order[$0] } }

        let scores = memory.compare(keys, with: [vDSP.add(multiplication: (usual, -0.5), about)]), cut = Search.cut(scores)
        let ranked = allowed.map { (n: $0, score: scores[$0] + (named[$0] ? 0.05 : 0)) }.sorted { ($0.score, $1.n) > ($1.score, $0.n) }
        let good = ranked.filter { $0.score >= cut || named[$0.n] }
        // With a date or a kind there may be nothing really good. Then the closest is better than nothing.
        let answer = good.isEmpty && question.hasFilter ? Array(ranked.prefix(8).filter { $0.score > Search.least * 0.7 }) : good
        return answer.map { order[$0.n] }
    }

    /// Below this, nothing really looks like it.
    static let least: Float = 0.05

    /// How well something has to fit. That's different for every question, so it depends on how well the best ones do.
    static func cut(_ scores: [Float]) -> Float {
        let seen = scores.filter { $0 > -1 }.sorted()
        guard seen.count > 0 else { return .infinity }
        let best = vDSP.mean(seen.suffix(max(1, min(5, seen.count / 4)))), middle = seen[seen.count / 2]
        return max(least, middle + 0.6 * (best - middle))
    }

    /// Which ones have all these words in their name.
    private func named(_ about: String) -> [Bool] {
        let words = about.precomposedStringWithCanonicalMapping.split { !$0.isLetter && !$0.isNumber }.filter { $0.count > 1 }.map { Array(" \($0)".utf8) }
        guard !words.isEmpty else { return Array(repeating: false, count: order.count) }
        return text.withUnsafeBytes { all in
            order.indices.map { n in words.allSatisfy { memmem(all.baseAddress! + ends[n], ends[n + 1] - ends[n], $0, $0.count) != nil } }
        }
    }
}
