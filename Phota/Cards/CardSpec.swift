import Foundation

/// What's on a card, in words. The frog writes it, and Phota draws it. So every card looks like it belongs here, whatever
/// it's about.
nonisolated struct CardSpec: Equatable, Sendable {
    enum Size: String, CaseIterable, Sendable { case small, medium, wide }
    enum Kind: String, CaseIterable, Sendable { case big, text, rows, checks, columns, bars, line, progress, counter, countdown, clock, drawing, photos, lyrics, agenda, game, buttons, divider }
    /// One line, one column, one box to tick, or one button.
    struct Item: Equatable, Sendable { var text = "", value = "", note = "", icon = "", ask = "", open = "", isDone = false }
    struct Part: Equatable, Sendable {
        var kind: Kind, text = "", note = "", icon = "", unit = "", value = "", of = "", to = "", zone = ""
        var step = 1.0, items: [Item] = [], values: [String] = [], labels: [String] = [], rows: [String] = []
        /// A game the frog wrote, and how many dots its screen has.
        var code = "", across = 66, down = 48
    }
    /// Where the numbers come from, and after how many minutes it looks again. A live one looks every few seconds, but only while
    /// you can see it.
    struct Source: Equatable, Sendable {
        var url: String, minutes = 30.0
        var isLive: Bool { minutes < 5 }
        var often: String { isLive ? "every \(CardSpec.plain((minutes * 60).rounded())) seconds, while you see it" : "every \(Int(minutes)) minutes" }
    }

    var title = "", color = "", icon = "", size = Size.medium, parts: [Part] = [], source: Source?, language = ""
    /// Only its title and the most important thing. Nil if nobody said so.
    var isFolded: Bool?
    /// Little pictures it painted itself, by name.
    var art: [String: [String]] = [:]

    struct Trouble: Error { var words: String }

    // MARK: Colours

    static let colors: [(name: String, ink: UInt32)] = zip(["sand", "lemon", "yellow", "orange", "red", "crimson", "pink", "magenta", "purple", "night", "blue", "sky", "ice", "teal", "green", "forest", "olive", "moss", "brown", "coffee", "grey", "slate", "black"], Style.inks).map { ($0, $1) } + [("paper", 0xFFF7E0)]
    var ink: UInt32 { CardSpec.colors.first { $0.name == color }?.ink ?? Style.inks[11] }

    // MARK: Reading

    /// Whatever isn't right, it says all of it at once.
    init(_ j: JSON) throws(Trouble) {
        var wrong: [String] = []
        func text(_ j: JSON) -> String { (j.text ?? j.number.map(CardSpec.plain) ?? "").split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces) }
        title = String(text(j["title"]).prefix(60))
        if title.isEmpty { wrong.append("title is missing") }
        color = text(j["color"]).lowercased()
        if color == "gray" { color = "grey" }
        if color.isEmpty { color = "sky" } else if !CardSpec.colors.contains(where: { $0.name == color }) { wrong.append("there's no color \(color). There is: \(CardSpec.colors.map(\.name).joined(separator: ", "))") }
        language = String(text(j["language"]).lowercased().prefix(8))
        if let s = j["size"].text { if let s = Size(rawValue: s.lowercased()) { size = s } else { wrong.append("size is small, medium or wide") } }
        for (name, rows) in j["art"].object {
            let r = rows.list.compactMap(\.text)
            if r.isEmpty || r.count > 16 || r.contains(where: { $0.count > 16 }) { wrong.append("art \"\(name)\" is a list of at most 16 rows of at most 16 letters") } else { wrong += CardSpec.paint(r, "art \"\(name)\""); art[name.lowercased()] = CardSpec.trim(r) }
        }
        func icon(_ j: JSON, _ place: String) -> String {
            let n = text(j).lowercased()
            if !n.isEmpty, !n.contains("{"), Icons.find(n) == nil, art[n] == nil { wrong.append("\(place): there's no icon \"\(n)\". There is: \(Icons.names.joined(separator: ", ")). Or paint it yourself in art") }
            return n
        }
        self.icon = icon(j["icon"], "icon")
        if case .bool(let f) = j["folded"] { isFolded = f }
        if j["source"] != .null {
            let url = j["source"]["url"].text ?? j["source"].text ?? ""
            if let u = URL(string: url), u.scheme == "https", u.host()?.contains(".") == true, u.user() == nil, url.count < 900 { source = Source(url: url, minutes: j["source"]["seconds"].number.map { min(299, max(2, $0)) / 60 } ?? min(1440, max(5, j["source"]["minutes"].number ?? 30))) } else { wrong.append("source.url has to be a full https link to JSON") }
        }
        let all = j["parts"].list
        if all.isEmpty { wrong.append("parts is empty") }
        if all.count > 12 { wrong.append("that's a lot of parts. At most 12") }
        for (n, p) in all.prefix(12).enumerated() {
            let place = "part \(n + 1)"
            guard let kind = Kind(rawValue: p["type"].text?.lowercased() ?? "") else { wrong.append("\(place): type is one of \(Kind.allCases.map(\.rawValue).joined(separator: ", "))"); continue }
            var part = Part(kind: kind, text: text(p["text"]), note: text(p["note"]), icon: icon(p["icon"], place), unit: text(p["unit"]), value: text(p["value"]), of: text(p["of"]), to: text(p["to"]), zone: text(p["zone"]))
            part.step = max(0.01, p["step"].number ?? 1)
            part.values = p["values"].list.map(text); part.labels = p["labels"].list.map(text)
            part.rows = p["rows"].list.compactMap(\.text)
            part.code = (p["code"].text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            part.items = p["items"].list.map { i in
                if let t = i.text { return Item(text: t) }
                return Item(text: text(i["text"]), value: text(i["value"]), note: text(i["note"]), icon: icon(i["icon"], place), ask: text(i["ask"]), open: text(i["open"]), isDone: i["done"].isTrue)
            }
            func most(_ n: Int, _ what: String) { if part.items.isEmpty { wrong.append("\(place): \(kind) needs items") } else if part.items.count > n { wrong.append("\(place): at most \(n) \(what)") } }
            switch kind {
            case .big: if part.text.isEmpty { wrong.append("\(place): big needs text") }
            case .text: if part.text.isEmpty { wrong.append("\(place): text needs text") }
            case .rows: most(10, "rows")
            case .checks: most(12, "things to tick")
            case .columns: most(size == .small ? 3 : size == .medium ? 5 : 8, "columns on a \(size) card")
            case .buttons:
                most(4, "buttons")
                if part.items.contains(where: { $0.text.isEmpty || ($0.ask.isEmpty == $0.open.isEmpty) }) { wrong.append("\(place): a button has a text, and either ask or open") }
            case .bars, .line:
                if part.values.count < 2 || part.values.count > (kind == .bars ? 24 : 120) { wrong.append("\(place): \(kind) needs 2 to \(kind == .bars ? 24 : 120) values") }
                if let bad = part.values.first(where: { !$0.contains("{") && Double($0) == nil }) { wrong.append("\(place): \"\(bad)\" isn't a number") }
                if !part.labels.isEmpty, kind == .bars, part.labels.count != part.values.count { wrong.append("\(place): as many labels as values, please") }
            case .progress, .counter:
                if !part.value.contains("{"), Double(part.value) == nil { wrong.append("\(place): \(kind) needs a number as value") }
                if kind == .progress, part.of.isEmpty { part.of = "100" }
                if !part.of.isEmpty, !part.of.contains("{"), (Double(part.of) ?? 0) <= 0 { wrong.append("\(place): of has to be more than 0") }
            case .countdown: if !part.to.contains("{"), Fill.date(part.to) == nil { wrong.append("\(place): to is a date like 2027-03-14 or 2027-03-14T18:30") }
            case .clock: if !part.zone.isEmpty, TimeZone(identifier: part.zone) == nil { wrong.append("\(place): zone is a name like Europe/Lisbon") }
            case .drawing:
                if part.rows.isEmpty || part.rows.count > 40 || part.rows.contains(where: { $0.count > 64 }) { wrong.append("\(place): a drawing is a list of at most 40 rows of at most 64 letters") } else { wrong += CardSpec.paint(part.rows, place); part.rows = CardSpec.square(part.rows) }
            case .photos: if part.text.isEmpty { wrong.append("\(place): photos needs text, what should be on them") }
            case .lyrics: if parts.contains(where: { $0.kind == .lyrics }) { wrong.append("\(place): one lyrics is enough") }
            case .agenda: if parts.contains(where: { $0.kind == .agenda }) { wrong.append("\(place): one agenda is enough") }
            case .game:
                if parts.contains(where: { $0.kind == .game }) { wrong.append("\(place): one game is enough") }
                if part.code.isEmpty { part.text = part.text.lowercased(); if !Console.ready.contains(part.text) { wrong.append("\(place): a game needs code. Or text is the name of a ready one: \(Console.ready.joined(separator: ", "))") } }
                if part.code.count > 30_000 { wrong.append("\(place): that's a lot of code. At most 30000 letters") }
                if let s = p["screen"].text {
                    let n = s.lowercased().split(separator: "x").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }, room = size == .small ? 80 : size == .medium ? 132 : 216
                    if n.count == 2, (24...room).contains(n[0]), (24...120).contains(n[1]) { (part.across, part.down) = (n[0], n[1]) } else { wrong.append("\(place): screen is like 66x48. On a \(size) card at most \(room)x120") }
                }
            case .divider: break
            }
            parts.append(part)
        }
        if source == nil, words.contains(where: { $0.contains("{") && $0.contains("}") }) { wrong.append("there are {places} to fill in, but no source to get them from") }
        if !wrong.isEmpty { throw Trouble(words: wrong.prefix(12).joined(separator: "\n")) }
    }

    private static func paint(_ rows: [String], _ place: String) -> [String] {
        let bad = Set(rows.joined()).filter { $0 != "." && $0 != " " && Icons.paint[$0] == nil }
        return bad.isEmpty ? [] : ["\(place): \(bad.sorted().map(String.init).joined(separator: " ")) isn't in the paint box. Use . for nothing, and \(Icons.paintNames)"]
    }
    /// All rows as long as the longest one.
    private static func square(_ rows: [String]) -> [String] { let w = rows.map(\.count).max() ?? 0; return rows.map { $0 + String(repeating: ".", count: w - $0.count) } }
    /// Without the empty rows and columns around it, so it ends up in the middle.
    private static func trim(_ rows: [String]) -> [String] {
        let grid = square(rows).map(Array.init)
        func isEmpty(_ all: [Character]) -> Bool { all.allSatisfy { Icons.paint[$0] == nil } }
        guard let top = grid.firstIndex(where: { !isEmpty($0) }), let low = grid.lastIndex(where: { !isEmpty($0) }) else { return square(rows) }
        let columns = grid[0].indices.filter { c in !isEmpty(grid.map { $0[c] }) }
        return grid[top...low].map { String($0[columns.first!...columns.last!]) }
    }

    /// 3 and not 3.0.
    static func plain(_ v: Double) -> String { v == v.rounded() && abs(v) < 1e15 ? String(Int(v)) : String(v) }

    /// Every text that's on it.
    private var words: [String] { [title, icon] + parts.flatMap { p in [p.text, p.note, p.icon, p.unit, p.value, p.of, p.to] + p.values + p.labels + p.items.flatMap { [$0.text, $0.value, $0.note, $0.icon] } } }

    // MARK: Writing

    /// The same words back, for the frog and for the file.
    var json: JSON {
        func tidy(_ all: [(String, JSON)]) -> JSON { .object(Dictionary(all.filter { $0.1 != "" && $0.1 != .list([]) && $0.1 != .null && $0.1 != .object([:]) }) { $1 }) }
        func list(_ s: [String]) -> JSON { .list(s.map { .text($0) }) }
        return tidy([
            ("title", .text(title)), ("color", .text(color)), ("icon", .text(icon)), ("size", .text(size.rawValue)), ("language", .text(language)),
            ("folded", isFolded == true ? .bool(true) : .null), ("source", source.map { ["url": .text($0.url), $0.isLive ? "seconds" : "minutes": .number($0.isLive ? ($0.minutes * 60).rounded() : $0.minutes)] } ?? .null), ("art", .object(art.mapValues(list))),
            ("parts", .list(parts.map { p in
                tidy([("type", .text(p.kind.rawValue)), ("text", .text(p.text)), ("note", .text(p.note)), ("icon", .text(p.icon)), ("unit", .text(p.unit)), ("value", .text(p.value)), ("of", .text(p.of)), ("to", .text(p.to)), ("zone", .text(p.zone)),
                      ("step", p.kind == .counter && p.step != 1 ? .number(p.step) : .null), ("values", list(p.values)), ("labels", list(p.labels)), ("rows", list(p.rows)), ("code", .text(p.code)), ("screen", p.kind == .game && !p.code.isEmpty ? .text("\(p.across)x\(p.down)") : .null),
                      ("items", .list(p.items.map { i in tidy([("text", .text(i.text)), ("value", .text(i.value)), ("note", .text(i.note)), ("icon", .text(i.icon)), ("ask", .text(i.ask)), ("open", .text(i.open)), ("done", p.kind == .checks ? .bool(i.isDone) : .null)]) }))])
            })),
        ])
    }

    /// Without the code of a game, for when that doesn't matter.
    var brief: JSON {
        var s = self
        for n in s.parts.indices where s.parts[n].code.count > 40 { s.parts[n].code = "(\(s.parts[n].code.count) letters. See_cards with the number of this card shows them)" }
        return s.json
    }

    // MARK: What the frog may write

    static let schema: JSON = [
        "type": "object", "required": ["title", "parts"],
        "properties": [
            "title": ["type": "string", "description": "a few words, on top of the card, in lowercase"],
            "color": ["type": "string", "enum": .list(colors.map { .text($0.name) }), "description": "the colour of the whole card. Pick one that suits what it's about, and not the same one every time"],
            "icon": ["type": "string", "description": "a little picture next to the title. Leave it out if there's a big one with the same icon"],
            "size": ["type": "string", "enum": ["small", "medium", "wide"], "description": "small is for one number or a clock, medium for most things, wide for charts with many values, long lists and forecasts of more than 5 days"],
            "language": ["type": "string", "description": "two letters, like nl. For the names of days and months, if it's not English"],
            "parts": ["type": "array", "description": "from top to bottom. Two to four parts is usually best", "items": [
                "type": "object", "required": ["type"],
                "properties": [
                    "type": ["type": "string", "enum": .list(Kind.allCases.map { .text($0.rawValue) }), "description": """
                        big: text in huge pixels (a number or one or two short words), with a note below it and an icon next to it. \
                        text: a sentence or two. \
                        rows: a list, every item has a text, and maybe a value on the right, a note, an icon, and something to open. \
                        checks: things to tick off, items with a text and done. \
                        columns: items next to each other, each with a text on top, an icon, a value and a note: a forecast, or a week. They're narrow, so every text there is short, like fri, 12° or 51%. \
                        bars: values with labels, for amounts that start at zero. \
                        line: values over time, with a first and a last label. \
                        progress: value, of, text. \
                        counter: a value the user can change with + and -, with text, step and maybe of. \
                        countdown: counts down to a moment. \
                        clock: the time in a zone, with a text. \
                        drawing: a picture you paint yourself, rows of letters. \
                        photos: the user's own photos of something, text says of what. \
                        lyrics: the words of the song that's playing now, live and in time with the music. Phota finds them by itself, for every song. It needs nothing else, and it shows how far the song is. Best on a wide card, with nothing below it. \
                        agenda: the user's own calendar for today, always up to date. Phota reads it by itself, and croaks a few minutes before something starts. It needs nothing else. \
                        game: a little game they play right on the card, with the arrow keys and space. Either a ready one, with only its name in text: snake, bricks, hop (a frog between reeds) or flies (catch them with your tongue), or one you write yourself in code. Below it stands how to play, in note. \
                        buttons: items with a text and ask (they say that to you) or open (a link, a path or an app). \
                        divider: a dotted line.
                        """],
                    "text": ["type": "string"], "note": ["type": "string"],
                    "icon": ["type": "string", "description": .text("one of: \(Icons.names.joined(separator: ", ")). Or a name from art")],
                    "value": ["type": ["number", "string"]], "of": ["type": ["number", "string"]], "unit": ["type": "string", "description": "for bars and line: what comes after a number, like ° or %"],
                    "step": ["type": "number"], "to": ["type": "string", "description": "a date, like 2027-03-14 or 2027-03-14T18:30"], "zone": ["type": "string", "description": "like Europe/Lisbon"],
                    "values": ["type": "array", "items": ["type": ["number", "string"]]], "labels": ["type": "array", "items": ["type": "string"]],
                    "rows": ["type": "array", "items": ["type": "string"], "description": .text("the rows of a drawing, at most 40 rows of 64 letters. Every letter is a pixel: . is nothing, \(Icons.paintNames)")],
                    "code": ["type": "string", "description": """
                        Only for a game: JavaScript, with a function step(t) that's called 30 times a second, and maybe a function start() for every new game. Keep your own variables outside of them. In step you move everything and draw the whole screen again. There's nothing around it: no page, no internet, no files, no pictures. What you have: \
                        W and H (the size of the screen), cls(c), px(x,y,c), rect(x,y,w,h,c), line(x0,y0,x1,y1,c), circle(x,y,r,c), draw(rows,x,y,back) with rows of letters like a drawing, text(s,x,y,c) in letters 7 dots high, middle(s,y,c), width(s), get(x,y), \
                        held(k) and hit(k) for left, right, up, down, a (space or a click) and b (x), where hit is only the moment they press it, rnd(n) for 0 to n-1, rnd(a,b), pick(list), beep(s) for hop, eat, hit, win, lose or tick, score(n) to set it and score() to read it, and over(words) when it's lost or won. After that Phota shows the score and starts again by itself. Colors are the letters of a drawing. \
                        Make it easy to begin and fair, with big shapes and few words, wait for a key before anything dangerous happens, and get harder slowly. The score is shown below the screen, so don't draw it.
                        """],
                    "screen": ["type": "string", "description": "for a game you write: how many dots across and down, like 66x48. That's what fits best on a medium card, and 108x60 or 72x40 on a wide one"],
                    "items": ["type": "array", "items": ["type": "object", "properties": ["text": ["type": "string"], "value": ["type": ["number", "string"]], "note": ["type": "string"], "icon": ["type": "string"], "done": ["type": "boolean"], "ask": ["type": "string"], "open": ["type": "string"]]]],
                ],
            ]],
            "source": ["type": "object", "required": ["url"], "description": """
                Only for numbers that change by themselves, like the weather or a price. A free https link that needs no key and gives JSON. \
                Phota gets it right away and keeps the card fresh, also after you're gone. In any text, value, label, icon or date you then write {path} where something from the JSON goes: {current.temperature_2m|0}, {daily.time.2|day}. \
                After a | comes how to write it: 0, 1 or 2 (decimals), sign (+1.2), short (12.3k), day (mon), date (14 mar), time (14:05), ago, lower, trend (the icon up or down), \
                sky (the icon for a weather code) and weather (words for a weather code). If something is wrong with it, you hear what's in the data. \
                For the weather, use https://api.open-meteo.com/v1/forecast?latitude=38.72&longitude=-9.14&current=temperature_2m,apparent_temperature,weather_code,is_day&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max&timezone=auto&forecast_days=5 \
                with the place you need, for exchange rates https://api.frankfurter.dev/v1/latest?base=EUR&symbols=USD, and for crypto https://api.coingecko.com/api/v3/simple/price?ids=bitcoin&vs_currencies=eur&include_24hr_change=true.
                """, "properties": ["url": ["type": "string"], "minutes": ["type": "number", "description": "after how many minutes it looks again, 5 or more"], "seconds": ["type": "number", "description": "live mode, instead of minutes: it looks again after so many seconds, 2 or more, but only while they see the card. For things that change all the time, like how busy a computer is. Be kind to free sites: 30 or more there"]]],
            "folded": ["type": "boolean", "description": "true folds the card to one line: its title, and the most important thing on it. They can fold and unfold any card on their home screen themselves with the arrow in its corner, so leave this out unless they ask"],
            "art": ["type": "object", "description": "icons you paint yourself, if none of the ready ones will do: a name, and rows of at most 16 letters, at most 16 rows. Same letters as a drawing", "additionalProperties": ["type": "array", "items": ["type": "string"]]],
            "replaces": ["type": "number", "description": "the number of the card this is a new version of. It then takes its place"],
        ],
    ]
}

/// Puts what a source says in the places that are waiting for it.
nonisolated struct Fill {
    let data: JSON
    /// Places there was nothing for.
    var missing: [String] = []

    private let tongue: Locale

    init(_ data: JSON, language: String = "") { self.data = data; tongue = Locale(identifier: language.isEmpty ? "en" : language) }

    /// Everything on a card, with what the source says in it.
    mutating func card(_ s: CardSpec) -> CardSpec {
        var s = s
        s.title = text(s.title); s.icon = text(s.icon)
        for n in s.parts.indices {
            for k in [\CardSpec.Part.text, \.note, \.icon, \.unit, \.value, \.of, \.to] { s.parts[n][keyPath: k] = text(s.parts[n][keyPath: k]) }
            s.parts[n].values = s.parts[n].values.map { text($0) }; s.parts[n].labels = s.parts[n].labels.map { text($0) }
            for i in s.parts[n].items.indices { for k in [\CardSpec.Item.text, \.value, \.note, \.icon] { s.parts[n].items[i][keyPath: k] = text(s.parts[n].items[i][keyPath: k]) } }
        }
        return s
    }

    /// What's at the end of a path like daily.time.0, and what it hangs on.
    static func find(_ path: String, in data: JSON) -> (value: JSON, parent: JSON) {
        var now = data, parent = JSON.null
        for key in path.replacingOccurrences(of: "[", with: ".").replacingOccurrences(of: "]", with: "").split(separator: ".") {
            parent = now
            if let n = Int(key), case .list(let l) = now { now = l.indices.contains(n) ? l[n] : n < 0 && l.indices.contains(l.count + n) ? l[l.count + n] : .null } else { now = now[String(key)] }
        }
        return (now, parent)
    }

    mutating func text(_ s: String) -> String {
        guard s.contains("{") else { return s }
        var out = "", rest = Substring(s)
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            out += rest[..<open]
            let inside = rest[rest.index(after: open)..<close].split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            out += inside.isEmpty ? "" : put(inside[0], Array(inside.dropFirst()))
            rest = rest[rest.index(after: close)...]
        }
        return out + rest
    }

    private mutating func put(_ path: String, _ how: [String]) -> String {
        let (value, parent) = Fill.find(path, in: data)
        let raw: String
        switch value { case .text(let t): raw = t; case .number(let n): raw = CardSpec.plain(n); case .bool(let b): raw = b ? "yes" : "no"; default: missing.append(path); return "?" }
        return how.reduce(raw) { Fill.write($1, $0, isNight: parent["is_day"].number == 0, tongue) }
    }

    static func write(_ how: String, _ s: String, isNight: Bool, _ tongue: Locale = Locale(identifier: "en")) -> String {
        let n = Double(s)
        switch how {
        case "0", "round": return n.map { String(format: "%.0f", $0 == 0 || abs($0) < 0.5 ? 0 : $0) } ?? s
        case "1", "2", "3", "4": return n.map { String(format: "%.\(how)f", $0) } ?? s
        case "sign": return n.map { ($0 > 0 ? "+" : "") + String(format: "%.1f", $0) } ?? s
        case "short": return n.map { v in let a = abs(v); return a >= 1e9 ? String(format: "%.1fb", v / 1e9) : a >= 1e6 ? String(format: "%.1fm", v / 1e6) : a >= 1e4 ? String(format: "%.1fk", v / 1e3) : a >= 100 ? String(format: "%.0f", v) : CardSpec.plain((v * 100).rounded() / 100) } ?? s
        case "trend": return (n ?? 0) < 0 ? "down" : "up"
        case "sky": return n.map { Icons.sky(Int($0), isNight: isNight).icon } ?? "cloud"
        case "weather": return n.map { Icons.sky(Int($0), isNight: isNight).words } ?? s
        case "lower": return s.lowercased()
        case "day": return date(s).map { $0.formatted(.dateTime.weekday(.abbreviated).locale(tongue)).lowercased() } ?? s
        case "date": return date(s).map { $0.formatted(.dateTime.day().month(.abbreviated).locale(tongue)).lowercased() } ?? s
        // A time without a zone is the time over there.
        case "time": return date(s).map { $0.formatted(date: .omitted, time: .shortened).lowercased().replacingOccurrences(of: "\u{202F}", with: " ") } ?? s
        case "ago": return date(s).map { ago($0) } ?? s
        default: return s
        }
    }
    static func ago(_ d: Date, now: Date = .now) -> String {
        let m = Int(now.timeIntervalSince(d) / 60)
        return m < 1 ? "just now" : m < 60 ? "\(m) min ago" : m < 1440 ? "\(m / 60) h ago" : m < 2880 ? "yesterday" : "\(m / 1440) days ago"
    }

    /// 2027-03-14, 2027-03-14T18:30, the same with a zone, or seconds since 1970.
    static func date(_ s: String) -> Date? {
        if let n = Double(s), n > 1e8 { return Date(timeIntervalSince1970: n > 1e11 ? n / 1000 : n) }
        if let d = try? Date(s, strategy: .iso8601) { return d }
        if let d = try? Date(s, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = .current; f.isLenient = false
        for form in ["yyyy-MM-dd", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd HH:mm:ss"] { f.dateFormat = form; if let d = f.date(from: s) { return d } }
        return nil
    }

    /// What there is, so the frog can find its way.
    static func map(_ j: JSON, _ depth: Int = 0) -> String {
        switch j {
        case .object(let o): return depth > 3 ? "{...}" : "{" + o.keys.sorted().prefix(24).map { "\($0): \(map(o[$0]!, depth + 1))" }.joined(separator: ", ") + (o.count > 24 ? ", ..." : "") + "}"
        case .list(let l): return l.isEmpty ? "[]" : "[\(l.count) times \(map(l[0], depth + 1))]"
        case .text(let t): return "\"\(t.prefix(28))\""
        default: return j.line
        }
    }
}
