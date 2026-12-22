import Foundation

/// Something the frog does by itself: once, later. Again and again. Or as soon as something happens.
nonisolated struct Job: Codable, Equatable, Identifiable, Sendable {
    /// A number on the internet, or a folder on this Mac. Looking there costs nothing, because it doesn't have to think.
    struct Watch: Codable, Equatable, Sendable {
        enum Test: String, Codable, CaseIterable, Sendable { case above, below, equals, not, contains, changes }
        var url = "", value = "", test = Test.changes, than = ""
        var folder = "", name = ""
    }

    var id: Int, name: String
    /// What it has to do then. Without this it only has to tell you something.
    var task = "", say = ""
    /// Just once, at this moment. Or at this minute of the day, on these days (1 is sunday, none is all of them). Or every so many minutes.
    var date: Date?, minute: Int?, days: [Int] = [], every: Double?
    /// Only between these minutes of the day, and not after this moment.
    var hours: [Int]?, until: Date?
    /// It doesn't stop after it told you.
    var goesOn = false
    var watch: Watch?
    /// The card it keeps fresh, and pages it may look at.
    var card: Int?, links: [String] = []
    /// A trick it offers to do then.
    var trick: Int?

    var made: Date, next: Date?
    /// How often it went wrong in a row, and why.
    var tries = 0, trouble = ""
    /// A note to itself for the next time. What it saw last, whether that was it, and since when a file is new.
    var memo = "", seen = "", isTrue = false, since: Date

    struct Trouble: Error { var words: String }
    static let most = 12

    /// It makes something again and again, so that has a place on your home screen.
    var isRegular: Bool { minute != nil && date == nil || goesOn }
    var isNow: Bool { date.map { $0 <= made } ?? false }

    // MARK: When

    /// The first time after this moment. Nil if it's over.
    func following(_ t: Date, _ calendar: Calendar = .current) -> Date? {
        var n: Date?
        if let date { n = date > t ? date : nil } else if let minute {
            n = (0...7).lazy.compactMap { d -> Date? in
                guard let day = calendar.date(byAdding: .day, value: d, to: calendar.startOfDay(for: t)), days.isEmpty || days.contains(calendar.component(.weekday, from: day)),
                      let at = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day) else { return nil }
                return at > t ? at : nil
            }.first
        } else if let every {
            n = t.addingTimeInterval(every * 60)
            if let hours, hours.count == 2, let at = n {
                let m = calendar.component(.hour, from: at) * 60 + calendar.component(.minute, from: at), isIn = hours[0] <= hours[1] ? m >= hours[0] && m <= hours[1] : m >= hours[0] || m <= hours[1]
                // The next morning, or later today.
                if !isIn { n = calendar.nextDate(after: at, matching: DateComponents(hour: hours[0] / 60, minute: hours[0] % 60), matchingPolicy: .nextTime) }
            }
        }
        if let until, let at = n, at > until { return nil }
        return n
    }

    /// How late it may still be. A reminder always comes, but a morning card at night is no use to anyone.
    var patience: TimeInterval { minute == nil || date != nil ? .infinity : (1...3).contains(days.count) ? 36 * 3600 : 10 * 3600 }

    static func clock(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened).lowercased().replacingOccurrences(of: "\u{202F}", with: " ") }
    private static func clock(_ minute: Int) -> String { clock(Calendar.current.startOfDay(for: .now).addingTimeInterval(Double(minute) * 60)) }
    static let dayNames = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"], longNames = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]

    /// "tomorrow at 7:30", "friday at 9:00".
    static func moment(_ d: Date, now: Date) -> String {
        let c = Calendar.current, far = c.dateComponents([.day], from: c.startOfDay(for: now), to: c.startOfDay(for: d)).day ?? 0
        let day = far == 0 ? "today" : far == 1 ? "tomorrow" : far == -1 ? "yesterday" : (2...6).contains(far) ? longNames[c.component(.weekday, from: d) - 1] : d.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "en"))).lowercased()
        return "\(day) at \(clock(d))"
    }

    /// When it does it, in a few words.
    func when(now: Date) -> String {
        if isNow { return "right now" }
        if let date { return Job.moment(date, now: now) }
        if let minute {
            let all = Set(days), day = all.isEmpty || all.count == 7 ? "every day" : all == [2, 3, 4, 5, 6] ? "every weekday" : all == [1, 7] ? "every weekend" : all.count == 1 ? "every \(Job.longNames[days[0] - 1])" : [2, 3, 4, 5, 6, 7, 1].filter(all.contains).map { Job.dayNames[$0 - 1] }.joined(separator: ", ")
            return "\(day) at \(Job.clock(minute))"
        }
        let m = every ?? 0, h = m / 60
        // How often it looks at a folder isn't interesting.
        let often = m < 5 ? "all the time" : m < 60 ? "every \(Int(m)) minutes" : h == 1 ? "every hour" : h == h.rounded() ? "every \(Int(h)) hours" : "every \(CardSpec.plain((h * 10).rounded() / 10)) hours"
        return watch != nil || !goesOn ? "watching, \(often)" : often
    }

    // MARK: Reading

    /// What the frog wrote down. Whatever isn't right, it says all of it at once.
    init(_ j: JSON, id: Int, now: Date) throws(Trouble) {
        var wrong: [String] = []
        let calendar = Calendar.current
        func text(_ j: JSON) -> String { (j.text ?? j.number.map(CardSpec.plain) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        func minutes(_ s: String) -> Int? {
            let p = s.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
            guard p.count == 2, let h = p[0], let m = p[1], (0..<24).contains(h), (0..<60).contains(m) else { return nil }
            return h * 60 + m
        }
        self.id = id; made = now; since = now
        name = String(text(j["name"]).split(whereSeparator: \.isNewline).joined(separator: " ").prefix(44))
        task = String(text(j["task"]).prefix(4000)); say = String(text(j["say"]).split(whereSeparator: \.isNewline).joined(separator: " ").prefix(240))
        if name.isEmpty { wrong.append("name is missing") }
        trick = j["trick"].number.map { Int($0) }
        if trick != nil { task = "" }
        if task.isEmpty, say.isEmpty, trick == nil { wrong.append("there's nothing to do. Give a task, or something to say") }

        for d in j["days"].list {
            if let n = d.text.flatMap({ t in Job.dayNames.firstIndex { t.lowercased().hasPrefix($0) } }) { days.append(n + 1) } else { wrong.append("days are mon, tue, wed, thu, fri, sat, sun") }
        }
        days = Array(Set(days)).sorted()
        let time = text(j["time"])
        if !time.isEmpty { minute = minutes(time); if minute == nil { wrong.append("time is like 07:30, with 24 hours") } }
        if let m = j["in_minutes"].number {
            date = now.addingTimeInterval(max(0, m) * 60); minute = nil; days = []
        } else if j["date"].text?.isEmpty == false {
            let d = text(j["date"])
            if let day = Fill.date(d) { date = d.contains("T") ? day : calendar.date(bySettingHour: (minute ?? 540) / 60, minute: (minute ?? 540) % 60, second: 0, of: day) } else { wrong.append("date is like 2027-03-14") }
            if let date, date <= now { wrong.append("\(d)\(time.isEmpty ? "" : " " + time) is over already. It's \(now.formatted(date: .abbreviated, time: .shortened)) now") }
            minute = nil; days = []
        } else if minute == nil, !days.isEmpty { minute = 540 }

        let w = j["watch"]
        if w != .null {
            var watch = Watch(url: text(w["url"]), value: text(w["value"]), than: text(w["than"]), folder: text(w["folder"]), name: text(w["name"]))
            if !watch.value.isEmpty, !watch.value.contains("{") { watch.value = "{\(watch.value)}" }
            if let t = w["is"].text { if let t = Watch.Test(rawValue: t.lowercased()) { watch.test = t } else { wrong.append("watch.is is one of: \(Watch.Test.allCases.map(\.rawValue).joined(separator: ", "))") } }
            if watch.url.isEmpty == watch.folder.isEmpty { wrong.append("watch needs either a url with a value, or a folder") } else if !watch.url.isEmpty {
                if URL(string: watch.url).map({ $0.scheme != "https" || $0.host()?.contains(".") != true || $0.user() != nil }) ?? true { wrong.append("watch.url has to be a full https link to JSON") }
                if watch.value.isEmpty { wrong.append("watch.value says where in the JSON to look, like {bitcoin.eur}") }
                if [.above, .below].contains(watch.test), Double(watch.than) == nil { wrong.append("watch.than has to be a plain number") }
                if [.equals, .not, .contains].contains(watch.test), watch.than.isEmpty { wrong.append("watch.than is missing") }
            }
            self.watch = watch
        }
        goesOn = j["again"].isTrue
        if date == nil, minute == nil {
            if let m = j["every"].number { every = m } else if let watch { every = watch.folder.isEmpty ? 10 : 1 } else { wrong.append("when? Give a time (every day, or on days), a date for just once, in_minutes, or every so many minutes") }
            // Thinking isn't free. Looking is.
            if let e = every { every = min(10080, max(watch == nil ? 30 : watch!.folder.isEmpty ? 5 : 1, e)) }
            if watch == nil, task.isEmpty, !goesOn { goesOn = true }
        }
        if let b = j["between"].text, !b.isEmpty { let p = b.split(separator: "-").map { minutes($0.trimmingCharacters(in: .whitespaces)) }; if p.count == 2, let a = p[0], let z = p[1], a != z { hours = [a, z] } else { wrong.append("between is like 08:00-22:00") } }
        if let u = j["until"].text, !u.isEmpty { if let d = Fill.date(u) { until = u.contains("T") ? d : calendar.date(bySettingHour: 23, minute: 59, second: 0, of: d) } else { wrong.append("until is a date") } }
        card = j["card"].number.map { Int($0) }
        next = date ?? following(now)
        if next == nil, wrong.isEmpty { wrong.append("that never happens. Look at the dates again") }
        if !wrong.isEmpty { throw Trouble(words: wrong.prefix(10).joined(separator: "\n")) }
    }

    // MARK: What the frog may plan

    static let schema: JSON = [
        "type": "object", "required": ["name"],
        "properties": [
            "name": ["type": "string", "description": "a few words in lowercase, like: morning card, bitcoin above 70k, water the cactus"],
            "task": ["type": "string", "description": "what you have to do then, as complete instructions to yourself: what to look up and where, what goes on the card and how it should look, in which language, and what's worth telling them. Leave it out if you only have to say something"],
            "say": ["type": "string", "description": "what you tell them then, one short sentence in your own voice. For a reminder, or for when what you watch happens. {path} puts something from the watched JSON in it, {file} the name of the new file"],
            "time": ["type": "string", "description": "HH:MM, 24 hours. Every day, unless you also give days or a date"],
            "days": ["type": "array", "items": ["type": "string", "enum": ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]], "description": "only on these days, every week"],
            "date": ["type": "string", "description": "YYYY-MM-DD, for something that happens just once, with time"],
            "in_minutes": ["type": "number", "description": "just once, so many minutes from now. 0 is right now, in the background, while they do something else"],
            "every": ["type": "number", "description": "minutes between two looks. Watching a number or a folder is free. With only a task you have to think every time, and that uses their claude limits: 180 is usually plenty, 30 is the least"],
            "between": ["type": "string", "description": "with every: only at these hours, like 08:00-22:00"],
            "until": ["type": "string", "description": "a date. After that it stops"],
            "again": ["type": "boolean", "description": "with every or watch: go on after it happened. Normally it's over once you've told them"],
            "watch": ["type": "object", "description": "looks at something without thinking, and only does the rest when it's so. Use this whenever you can. Either a number from a free https link that gives JSON (like the source of a card), or a folder where something new has to land", "properties": [
                "url": ["type": "string"], "value": ["type": "string", "description": "where in the JSON, like {bitcoin.eur} or {daily.precipitation_sum.1}"],
                "is": ["type": "string", "enum": .list(Watch.Test.allCases.map { .text($0.rawValue) })], "than": ["type": ["number", "string"]],
                "folder": ["type": "string", "description": "full path"], "name": ["type": "string", "description": "only files with these words in the name"],
            ]],
            "trick": ["type": "number", "description": "the number of a trick to offer them then, for: do the friday thing every friday. You can't do tricks by yourself, so when it's time you ask if you should, and they press yes. Leave out task"],
            "card": ["type": "number", "description": "the number of a card that's there already, if that's the one to make fresh every time"],
            "replaces": ["type": "number", "description": "the number of the plan this is a new version of"],
        ],
    ]
}

/// Something the frog has to tell you, from when you weren't there.
nonisolated struct News: Codable, Equatable, Identifiable, Sendable {
    var id: Int, name: String, words: String, card: Int?, file: String?, at: Date
    /// A trick it wants to do for you.
    var trick: Int?
    /// It came to tell you. And you've seen it.
    var isTold = false, isRead = false

    /// What fits on its label.
    var line: String { card != nil && words.count > 64 ? "\(name) is ready. click me" : words.count <= 64 ? words : "\(name)! click me" }
}
