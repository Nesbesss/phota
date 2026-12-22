import Foundation

/// Type to find. Every word has to be somewhere in a photo's name, its folders, its kind or its date:
/// "beach", "png 2024", "video december", "screenshot today".
nonisolated struct Find: Sendable {
    private var text: [UInt8] = []
    private var ends: [Int] = [0]
    /// For each stretch of text, which item it belongs to.
    private let order: [Int]

    init(_ order: [Int], in items: [Item], calendar: Calendar = .current) {
        self.order = order
        let home = NSHomeDirectory()
        let months = calendar.standaloneMonthSymbols.map { $0.lowercased() }, days = calendar.standaloneWeekdaySymbols.map { $0.lowercased() }
        let today = calendar.startOfDay(for: .now).timeIntervalSinceReferenceDate
        for i in order {
            let item = items[i], date = calendar.dateComponents([.year, .month, .weekday, .day], from: Date(timeIntervalSinceReferenceDate: item.date))
            var line = (item.path.map { $0.hasPrefix(home) ? String($0.dropFirst(home.count)) : $0 } ?? "photos library " + item.name).lowercased()
            line += item.isVideo ? " video movie" : item.isScreenshot ? " photo screenshot" : " photo"
            line += " \(date.day!) \(months[date.month! - 1]) \(date.year!) \(days[date.weekday! - 1])"
            if item.date >= today { line += " today" } else if item.date >= today - 86400 { line += " yesterday" }
            text += Array(line.precomposedStringWithCanonicalMapping.utf8)
            ends.append(text.count)
        }
    }

    func callAsFunction(_ query: String) -> [Int] {
        let words = query.lowercased().precomposedStringWithCanonicalMapping.split(separator: " ").map { Array($0.utf8) }
        guard !words.isEmpty else { return order }
        return text.withUnsafeBytes { all in
            order.indices.filter { n in
                words.allSatisfy { memmem(all.baseAddress! + ends[n], ends[n + 1] - ends[n], $0, $0.count) != nil }
            }.map { order[$0] }
        }
    }
}
