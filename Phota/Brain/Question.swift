import Foundation

/// Takes a question apart. "Show me videos of my dog from last summer" is: only videos, made between June and September
/// of last year, about "dog".
nonisolated struct Question: Equatable, Sendable {
    enum Kind: Sendable { case video, moving, screenshot }

    /// What's left: what it should look like.
    private(set) var about = ""
    private(set) var kind: Kind?
    /// "png", "heic" and so on.
    private(set) var ending: String?
    /// From this moment, until (but not at) that one. In seconds since 2001.
    private(set) var from: Double?, until: Double?
    /// "In June", of any year.
    private(set) var month: Int?

    var hasFilter: Bool { kind != nil || ending != nil || from != nil || until != nil || month != nil }

    private static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
    private static let days = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    private static let seasons = ["spring": 3, "summer": 6, "autumn": 9, "fall": 9, "winter": 12]
    private static let endings: Set<String> = ["png", "jpg", "jpeg", "heic", "webp", "tiff", "bmp", "avif", "psd", "mov", "mp4"]
    private static let kinds: [String: Kind] = ["video": .video, "videos": .video, "movie": .video, "movies": .video, "clip": .video, "clips": .video, "gif": .moving, "gifs": .moving, "screenshot": .screenshot, "screenshots": .screenshot]
    /// Words around a question that say nothing about the photo itself.
    private static let polite: Set<String> = [
        "hey", "hi", "frog", "please", "can", "could", "you", "show", "find", "get", "give", "search", "look", "looking", "for", "me", "i", "i'm", "want", "need", "to", "see", "all", "any", "every", "some", "my", "the", "a", "an", "of", "with", "from", "in", "on", "at",
        "where", "which", "that", "is", "are", "was", "were", "there", "has", "have", "do", "photo", "photos", "picture", "pictures", "pic", "pics", "image", "images", "shot", "shots", "one", "ones", "what", "and", "taken", "made", "about", "am",
    ]

    init(_ text: String, now: Date = .now, calendar: Calendar = .current) {
        var words = text.lowercased().split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:?!\"“”()")) }.filter { !$0.isEmpty }
        // "The 3rd of april" is "3rd april".
        for n in words.indices.reversed() where n > 0 && n + 1 < words.count && words[n] == "of" && words[n - 1].first!.isNumber && Question.months.contains(words[n + 1]) { words.remove(at: n) }
        let alone = words.count == 1
        var n = 0
        while n < words.count {
            let w = words[n]
            if let found = Question.kinds[w], kind == nil { kind = found; words.remove(at: n); continue }
            if Question.endings.contains(w), ending == nil { ending = w; words.remove(at: n); continue }
            // "since", "before" and "after" say on which side of the date.
            let isAfter = ["since", "after"].contains(w), isBefore = ["before", "until"].contains(w), hasPreposition = isAfter || isBefore || ["in", "from", "on", "of", "during", "around"].contains(w)
            var at = hasPreposition ? n + 1 : n
            if hasPreposition, at < words.count, words[at] == "the" { at += 1 }
            if from == nil, until == nil, month == nil, let (time, length) = Question.time(Array(words[at...]), isAlone: hasPreposition || alone, now, calendar) {
                switch time {
                case .span(let a, let b):
                    from = isBefore ? nil : (w == "after" ? b : a)?.timeIntervalSinceReferenceDate
                    until = isAfter ? nil : (isBefore ? a : b)?.timeIntervalSinceReferenceDate
                case .month(let m): month = m
                }
                words.removeSubrange(n..<(at + length))
                continue
            }
            n += 1
        }
        while let first = words.first, Question.polite.contains(first) { words.removeFirst() }
        while let last = words.last, Question.polite.contains(last) { words.removeLast() }
        about = words.joined(separator: " ")
    }

    private enum Time { case span(Date?, Date?), month(Int) }

    /// Reads a moment at the start of these words: "yesterday", "last summer", "12 march 2024", "2 years ago". Also says how many words it took.
    private static func time(_ words: [String], isAlone: Bool, _ now: Date, _ calendar: Calendar) -> (Time, Int)? {
        guard let w = words.first else { return nil }
        let next = words.count > 1 ? words[1] : "", third = words.count > 2 ? words[2] : ""
        let today = calendar.startOfDay(for: now), year = calendar.component(.year, from: now)
        func add(_ unit: Calendar.Component, _ n: Int, _ to: Date) -> Date { calendar.date(byAdding: unit, value: n, to: to)! }
        func start(_ unit: Calendar.Component, _ d: Date) -> Date { calendar.dateInterval(of: unit, for: d)!.start }
        func span(_ unit: Calendar.Component, _ a: Date, _ n: Int = 1) -> Time { .span(a, add(unit, n, a)) }
        func date(_ y: Int, _ m: Int, _ d: Int = 1) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d))! }
        func aYear(_ s: String) -> Int? { s.count == 4 ? Int(s).flatMap { (1900...year).contains($0) ? $0 : nil } : nil }

        switch w {
        case "today": return (span(.day, today), 1)
        case "yesterday": return (span(.day, add(.day, -1, today)), 1)
        case "this", "last", "past":
            let back = w == "this" ? 0 : -1
            switch next {
            case "week": return (span(.weekOfYear, add(.weekOfYear, back, start(.weekOfYear, now))), 2)
            case "month": return (span(.month, add(.month, back, start(.month, now))), 2)
            case "year": return (span(.year, add(.year, back, start(.year, now))), 2)
            case "weekend":
                let saturday = calendar.nextDate(after: add(.day, 1, today), matching: DateComponents(weekday: 7), matchingPolicy: .nextTime, direction: .backward)!
                return (span(.day, saturday, 2), 2)
            case "christmas":
                let y = now >= date(year, 12, 24) && back == 0 ? year : year - 1
                return (span(.day, date(y, 12, 24), 4), 2)
            default:
                if let m = seasons[next] {
                    // The last one that has begun; "last" is the one before if we're still in it.
                    var y = year
                    while date(y, m) > now { y -= 1 }
                    if back < 0, add(.month, 3, date(y, m)) > now { y -= 1 }
                    return (span(.month, date(y, m), 3), 2)
                }
                if let m = months.firstIndex(of: next) {
                    var y = year
                    while date(y, m + 1) > now { y -= 1 }
                    if back < 0, add(.month, 1, date(y, m + 1)) > now { y -= 1 }
                    return (span(.month, date(y, m + 1)), 2)
                }
                if let d = days.firstIndex(of: next) {
                    return (span(.day, calendar.nextDate(after: today, matching: DateComponents(weekday: d + 1), matchingPolicy: .nextTime, direction: .backward)!), 2)
                }
                return nil
            }
        default: break
        }
        // "3 weeks ago", "a year ago"
        if third == "ago", let n = ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "a few": 3][w] ?? Int(w), (0...200).contains(n) {
            switch next {
            case "day", "days": return (span(.day, add(.day, -n, today)), 3)
            case "week", "weeks": return (span(.weekOfYear, start(.weekOfYear, add(.weekOfYear, -n, now))), 3)
            case "month", "months": return (span(.month, start(.month, add(.month, -n, now))), 3)
            // A year ago is around this time last year, not all of it.
            case "year", "years": let day = add(.year, -n, today); return (.span(add(.day, -21, day), add(.day, 22, day)), 3)
            default: break
            }
        }
        if let y = aYear(w) { return (span(.year, date(y, 1)), 1) }
        if let m = seasons[w], let y = aYear(next) { return (span(.month, date(y, m), 3), 2) }
        if w == "christmas", let y = aYear(next) { return (span(.day, date(y, 12, 24), 4), 2) }
        // "12 march 2024", "march 12", "june 2022", "in june"
        func day(_ s: String) -> Int? { Int(s.replacing(#/(st|nd|rd|th)$/#, with: "")).flatMap { (1...31).contains($0) ? $0 : nil } }
        if let m = months.firstIndex(where: { $0 == w || (w.count == 3 && $0.hasPrefix(w)) }) {
            if let y = aYear(next) { return (span(.month, date(y, m + 1)), 2) }
            if let d = day(next) {
                if let y = aYear(third) { return (span(.day, date(y, m + 1, d)), 3) }
                return (span(.day, date(date(year, m + 1, d) > now ? year - 1 : year, m + 1, d)), 2)
            }
            // "May" and "march" are also just words.
            return isAlone || !["may", "march", "mar"].contains(w) && w.count > 3 ? (.month(m + 1), 1) : nil
        }
        if let d = day(w), let m = months.firstIndex(where: { $0 == next || (next.count == 3 && $0.hasPrefix(next)) }) {
            if let y = aYear(third) { return (span(.day, date(y, m + 1, d)), 3) }
            return (span(.day, date(date(year, m + 1, d) > now ? year - 1 : year, m + 1, d)), 2)
        }
        return nil
    }

    /// Whether this one can be an answer, going by everything except what it looks like.
    func allows(_ item: Item, calendar: Calendar = .current) -> Bool {
        if let from, item.date < from { return false }
        if let until, item.date >= until { return false }
        let ending = (item.path ?? item.name).split(separator: ".").last?.lowercased() ?? ""
        switch kind {
        case .video: if !item.isVideo { return false }
        case .moving: if ending != "gif" { return false }
        case .screenshot: if !item.isScreenshot { return false }
        case nil: break
        }
        if let mine = self.ending, ending != mine, !(mine == "jpg" && ending == "jpeg"), !(mine == "jpeg" && ending == "jpg") { return false }
        if let month { return calendar.component(.month, from: Date(timeIntervalSinceReferenceDate: item.date)) == month }
        return true
    }
}
