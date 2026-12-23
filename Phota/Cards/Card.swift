import CoreGraphics
import Foundation

/// A card the frog made. It knows what's on it, draws itself pixel by pixel in the style of the record player, and what you
/// can press on it works.
final class Card {
    enum Hit: Equatable { case check(Int, Int), button(Int, Int), row(Int, Int), less(Int), more(Int), photo(Int), game(Int), event(Int), calendar, fold, body }
    /// What pressing something comes down to.
    enum Act: Equatable { case changed, folded, ask(String), open(String), photo, play, join(String), calendar, nothing }

    static let unit = 2.0, tallest = 200
    private static let side = 10, gap = 7

    let number: Int
    private(set) var spec: CardSpec
    /// The same, with what the source says in it.
    private(set) var now: CardSpec
    private(set) var data: JSON?, fetched: Date?
    /// It's on the main menu.
    var isKept = false
    var calm = false
    /// Someone else made it. And what you've let its buttons do already.
    var isGift = false, trusted: Set<String> = []
    /// Which photos are on it, and which one you see.
    var photos: [Int] = [], shown = 0
    let slides = Slides()

    private(set) var canvas = Canvas(width: 1, height: 1), high = 0
    /// The game on it, and the picture you see while nobody plays.
    private(set) var console: Console?, stillGame: Canvas?
    private var isPeeking = false, day = -1
    /// Where the game goes, and how big its dots are.
    private(set) var gameWindow: (x: Int, y: Int, w: Int, h: Int, k: Int)?
    var onBeep: (Console.Beep) -> Void = { _ in }, onOver: (_ score: Int, _ isBest: Bool) -> Void = { _, _ in }
    /// Where the photos go, in its own pixels.
    private(set) var window: (x: Int, y: Int, w: Int, h: Int)?
    private var zones: [(hit: Hit, x: Int, y: Int, w: Int, h: Int)] = []
    private var hovered: Hit?, pressed: Hit?, age = 0.0, clock = Date.now, isStale = true, moves = false, ticks = false, wasTick = -1, wasSecond = -1, struck: (hit: Hit, age: Double)?, isLate = false
    private var verse = Verse()
    /// A countdown got to zero while you were looking.
    var onRing: () -> Void = {}

    init(_ number: Int, _ spec: CardSpec, data: JSON? = nil, fetched: Date? = nil) {
        self.number = number; self.spec = spec; now = spec; self.data = data; self.fetched = fetched
        if hasAgenda { Agenda.shared.freshen() }
        fill()
        isLate = countdown.map { $0 <= .now } ?? false
    }

    // MARK: What's on it

    var wide: Int { switch spec.size { case .small: 100; case .medium: 152; case .wide: 236 } }
    var size: CGSize { CGSize(width: Double(wide) * Card.unit, height: Double(high) * Card.unit) }
    private var inside: Int { wide - 2 * Card.side }
    var title: String { now.title.isEmpty ? spec.title : now.title }
    var isFolded: Bool { spec.isFolded == true }
    var hasLyrics: Bool { spec.parts.contains { $0.kind == .lyrics } }
    /// It moves along by itself, every few seconds or all the time.
    var isAlive: Bool { hasLyrics || hasAgenda || spec.source?.isLive == true }
    var hasAgenda: Bool { spec.parts.contains { $0.kind == .agenda } }
    var gameAt: Int? { spec.parts.firstIndex { $0.kind == .game } }
    var isPlaying: Bool { console?.isOn == true }
    var hasPhotos: Bool { spec.parts.contains { $0.kind == .photos } }
    var wantsPhotos: String? { spec.parts.first { $0.kind == .photos }?.text }

    /// What couldn't be filled in.
    @discardableResult
    private func fill() -> [String] {
        var f = Fill(data ?? .null, language: spec.language)
        now = f.card(spec)
        isStale = true
        measure()
        return spec.source == nil ? [] : f.missing
    }

    /// News from the source. Returns the places there was nothing for.
    func take(_ new: JSON, at time: Date = .now) -> [String] { data = new; fetched = time; return fill() }

    /// The frog made a new version of it.
    func become(_ s: CardSpec, data: JSON?, fetched: Date?) { let was = spec.isFolded; spec = s; spec.isFolded = s.isFolded ?? was; self.data = data; self.fetched = fetched; age = 0; photos = []; shown = 0; console?.stop(); console = nil; stillGame = nil; fill() }

    var isOld: Bool { guard let s = spec.source else { return false }; return fetched.map { $0.timeIntervalSinceNow < -s.minutes * 60 } ?? true }
    private var countdown: Date? { now.parts.first { $0.kind == .countdown }.flatMap { Fill.date($0.to) } }

    // MARK: What you do with it

    func part(at p: (x: Double, y: Double)) -> Hit? {
        guard p.x >= 0, p.y >= 0, p.x < Double(wide), p.y < Double(high) else { return nil }
        return zones.first { p.x >= Double($0.x) && p.x < Double($0.x + $0.w) && p.y >= Double($0.y) && p.y < Double($0.y + $0.h) }?.hit ?? .body
    }
    func frame(of hit: Hit) -> (x: Int, y: Int, w: Int, h: Int)? { zones.first { $0.hit == hit }.map { ($0.x, $0.y, $0.w, $0.h) } }
    var hits: [Hit] { zones.map(\.hit) }

    func press(_ hit: Hit) -> Act {
        struck = (hit, age); isStale = true
        switch hit {
        case .check(let p, let i): spec.parts[p].items[i].isDone.toggle(); fill(); return .changed
        case .less(let p), .more(let p):
            guard let v = Double(now.parts[p].value) else { return .nothing }
            let step = spec.parts[p].step, new = hit == .more(p) ? v + step : v - step
            spec.parts[p].value = CardSpec.plain((max(min(0, v), new) * 1000).rounded() / 1000)
            fill(); return .changed
        case .button(let p, let i), .row(let p, let i): let t = now.parts[p].items[i]; return !t.ask.isEmpty ? .ask(t.ask) : !t.open.isEmpty ? .open(t.open) : .nothing
        case .photo: return .photo
        case .game: return .play
        case .event(let n): let e = coming(clock).list; return e.indices.contains(n) && !e[n].link.isEmpty ? .join(e[n].link) : .nothing
        case .calendar: return .calendar
        case .fold: spec.isFolded = !isFolded; fill(); return .folded
        case .body: return .nothing
        }
    }

    /// Whether pressing it does something.
    func isLive(_ hit: Hit) -> Bool { switch hit { case .body: false; case .photo: !photos.isEmpty; case .event(let n): coming(clock).list.indices.contains(n) && !coming(clock).list[n].link.isEmpty; default: true } }

    /// The same in words, for someone who listens.
    func name(of hit: Hit) -> String {
        switch hit {
        case .check(let p, let i): let t = now.parts[p].items[i]; return t.text + (t.isDone ? ", done" : ", not done")
        case .button(let p, let i), .row(let p, let i): return now.parts[p].items[i].text
        case .less(let p): return "\(now.parts[p].text), less"
        case .more(let p): return "\(now.parts[p].text), more"
        case .photo(let p): return "Photos: \(now.parts[p].text)"
        case .game(let p): return isPlaying ? "Playing. Escape stops it" : "Play \(now.parts[p].code.isEmpty ? now.parts[p].text : title)"
        case .event(let n): let e = coming(clock).list; return e.indices.contains(n) ? "Join \(e[n].title)" : ""
        case .calendar: return "Let me see your calendar"
        case .fold: return isFolded ? "Unfold \(title)" : "Fold \(title)"
        case .body: return title
        }
    }
    var spoken: String {
        let all = now.parts.flatMap { p -> [String] in
            switch p.kind {
            case .big, .text: [p.text, p.note]
            case .rows, .columns: p.items.map { [$0.text, $0.icon, $0.value, $0.note].filter { !$0.isEmpty }.joined(separator: " ") }
            case .bars, .line: [p.text] + (p.labels.count == p.values.count ? zip(p.labels, p.values).map { "\($0) \($1)\(p.unit)" } : p.values)
            case .progress, .counter: ["\(p.text) \(p.value)" + (p.of.isEmpty ? "" : " of \(p.of)")]
            case .countdown: [p.text, Card.left(until: Fill.date(p.to) ?? .now, from: .now).joined(separator: " ")]
            case .clock: [p.text, time(p.zone, .now)]
            case .lyrics: [verse.song.map { "\($0.title) by \($0.artist)" } ?? "", verse.excuse.isEmpty ? verse.words : verse.excuse]
            case .agenda: coming(.now).list.map { ($0.isAllDay ? "all day" : Agenda.time($0.start)) + " " + $0.title }
            case .game: ["A game. " + p.note, p.value.isEmpty ? "" : "Best score \(p.value)"]
            case .checks, .buttons, .divider, .drawing, .photos: []
            }
        }
        return ([title] + all.filter { !$0.isEmpty }).joined(separator: ". ")
    }

    // MARK: Time

    /// It's new here: the bars grow again.
    func appear() { age = calm ? 9 : 0; isStale = true }

    /// True if it looks different from a moment ago.
    func step(_ dt: Double, over: Hit?, holding: Hit? = nil) -> Bool {
        age += dt
        if over != hovered || holding != pressed { hovered = over; pressed = holding; isStale = true }
        let tick = calm ? 0 : Int(age / 0.42)
        if tick != wasTick { wasTick = tick; if moves { isStale = true } }
        if ticks {
            clock = .now
            let s = Int(clock.timeIntervalSinceReferenceDate)
            if s != wasSecond { wasSecond = s; isStale = true }
            if !isLate, let c = countdown, c <= clock { isLate = true; if age > 1 { onRing() } }
        }
        if hasAgenda, day != Agenda.shared.edition &* 1441 &+ Int(clock.timeIntervalSinceReferenceDate / 60) % 1441 {
            day = Agenda.shared.edition &* 1441 &+ Int(clock.timeIntervalSinceReferenceDate / 60) % 1441
            Agenda.shared.freshen()
            fill()
        }
        if gameAt != nil, !isFolded { play(dt) }
        if hasLyrics, verse.step(dt, room: inside, size: spec.size, calm: calm, wrap: { lines($0, $1, most: 9) }) { isStale = true }
        if age < 1.6 || struck.map({ age - $0.age < 0.4 }) ?? false { isStale = true }
        guard isStale else { return false }
        isStale = false
        draw()
        return true
    }

    // MARK: Playing

    private var game: Console.Game? { gameAt.flatMap { n in let p = spec.parts[n]; return (p.code.isEmpty ? Console.code(p.text) : p.code).map { Console.Game(code: $0, w: p.across, h: p.down) } } }

    /// Your keys are for this game now.
    func startGame() {
        if console == nil, let game { console = Console(game) }
        guard let console else { return }
        console.onBeep = { [weak self] in self?.onBeep($0) }
        console.onStop = { [weak self] in self?.isStale = true }
        console.onOver = { [weak self] s in
            guard let self, let n = self.gameAt else { return }
            let isBest = s > 0 && s > (Int(self.spec.parts[n].value) ?? 0)
            if isBest { self.spec.parts[n].value = String(s); self.now.parts[n].value = String(s) }
            self.onOver(s, isBest)
        }
        console.play()
        fill()
    }
    func stopGame() { console?.stop() }
    /// How the game looks while nobody plays it.
    func show(still c: Canvas?) { stillGame = c; isStale = true }

    private func play(_ dt: Double) {
        if let console { let old = console.trouble; if console.step(dt) { isStale = true }; if console.trouble != old { fill() } }
        // How it looks before you've played it.
        guard console?.picture == nil, stillGame == nil, !isPeeking, age > 0.2, let game else { return }
        isPeeking = true
        Task { [weak self] in let p = await Console.tryOut(game, steps: 1).picture; self?.stillGame = p ?? Canvas(width: game.w, height: game.h); self?.isPeeking = false; self?.isStale = true }
    }

    // MARK: Your day

    /// What's still to come today, or else tomorrow.
    private func coming(_ now: Date) -> (list: [Agenda.Event], isTomorrow: Bool, had: Int) {
        let c = Calendar.current, night = c.startOfDay(for: now).addingTimeInterval(86400), all = Agenda.shared.events
        let today = all.filter { $0.start < night }, left = today.filter { $0.end > now }, most = spec.size == .small ? 1 : 6
        if !left.isEmpty { let next = left.filter { !$0.isAllDay }; return (Array((spec.size == .small && !next.isEmpty ? next : left).prefix(most)), false, today.count) }
        return (Array(all.filter { $0.start >= night }.prefix(spec.size == .small ? 1 : 3)), true, today.count)
    }

    private func until(_ e: Agenda.Event, _ now: Date) -> String {
        if e.isAllDay { return "" }
        if e.isOn(now) { return "until \(Agenda.time(e.end))" }
        let m = Int((e.start.timeIntervalSince(now) / 60).rounded(.up))
        return m <= 1 ? "in a minute" : m < 60 ? "in \(m) minutes" : m < 180 ? "in \(m / 60) hour\(m >= 120 ? "s" : "")" + (m % 60 >= 5 ? " \(m % 60)" : "") : ""
    }

    private func agenda(_ y: inout Int) {
        let x0 = Card.side, right = wide - Card.side
        ticks = true
        guard Agenda.shared.isAllowed == true else {
            for l in lines(Agenda.shared.isAllowed == nil ? "may i see your calendar? it stays on this mac." : "macos doesn't let me see your calendar.", inside, most: 4) { font.write(l, x0, y, strong, on: &canvas); y += 11 }
            y += 3
            let words = Agenda.shared.isAllowed == nil ? "have a look" : "open settings", w = font.width(words) + 13
            canvas.block(x0..<(x0 + w), y..<(y + 17), hovered == .calendar ? Color.mix(strong, ink, 0.2) : strong)
            font.write(words, x0 + 7, y + 5, ink, on: &canvas)
            zones.append((.calendar, x0 - 2, y - 2, w + 4, 21))
            y += 17
            return
        }
        let (list, isTomorrow, had) = coming(clock)
        if isTomorrow { for l in lines(had > 0 ? "that was it for today" : list.isEmpty ? "nothing today, and nothing tomorrow" : "nothing today", inside, most: 2) { font.write(l, x0, y, strong, on: &canvas); y += 11 }; if !list.isEmpty { y += 4; font.write("tomorrow", x0, y, soft, on: &canvas); y += 12 } }
        if spec.size == .small, let e = list.first {
            big(e.isAllDay ? "today" : Agenda.time(e.start), unit: "", icon: "", note: e.title.lowercased(), &y)
            let u = isTomorrow ? "" : until(e, clock)
            if !u.isEmpty { y += 9; font.write(short(u, inside), x0, y, soft, on: &canvas); y += 7 }
            return
        }
        let times = list.map { $0.isAllDay ? "" : Agenda.time($0.start) }, side = (times.map(font.width).max() ?? 0) + 7
        let first = isTomorrow ? nil : list.firstIndex { !$0.isAllDay }
        for (n, e) in list.enumerated() {
            let hit = Hit.event(n), isLink = !e.link.isEmpty, left = n == first ? until(e, clock) : "", words = left.isEmpty && isLink && n == first ? "click to join" : left, high = words.isEmpty ? 13 : 23
            if isLink, hovered == hit { canvas.block((x0 - 4)..<(right + 4), (y - 3)..<(y + high - 3), dark) }
            for v in -1..<(high - 5) { for h in 0..<3 { canvas.set(x0 + h, y + v, e.color) } }
            let c = e.isAllDay ? soft : strong
            font.write(times[n], x0 + 7, y, c, on: &canvas)
            let at = e.isAllDay ? x0 + 7 : x0 + 7 + side
            font.write(short(e.title.lowercased(), right - at - (isLink ? 9 : 0)), at, y, c, on: &canvas)
            if isLink { for k in 0..<4 { canvas.set(right - 5 + k, y + k, c); canvas.set(right - 5 + k, y + 6 - k, c) }; zones.append((hit, x0 - 4, y - 3, right - x0 + 8, high)) }
            if !words.isEmpty { font.write(short(words, right - at), at, y + 10, soft, on: &canvas) }
            y += high
        }
        y -= list.isEmpty ? 4 : 6
    }

    private func screen(_ n: Int, _ p: CardSpec.Part, _ y: inout Int) {
        let k = max(1, min(inside / p.across, 124 / p.down)), w = p.across * k, h = p.down * k, x = Card.side + (inside - w) / 2, isOn = isPlaying
        canvas.block((x - 2)..<(x + w + 2), (y - 2)..<(y + h + 2), Color.mix(ink, Style.ink, 0.72))
        gameWindow = (x, y, w, h, k)
        let y0 = y
        if let c = console?.picture ?? stillGame, c.width == p.across, c.height == p.down {
            for b in 0..<h { for a in 0..<w { let d = c.pixels[b / k * c.width + a / k]; if d.w > 0 { canvas.set(x + a, y + b, bytes: d) } } }
        }
        if !isOn {
            let words = console?.trouble != nil ? "click to try again" : "click to play", long = font.width(words) + 12, left = x + (w - long) / 2, top = y + h - 21 - (hovered == .game(n) ? 1 : 0)
            canvas.block(left..<(left + long), top..<(top + 15), hovered == .game(n) ? Style.paper : Color.mix(Style.paper, Style.ink, 0.12))
            font.write(words, left + 6, top + 4, Style.ink, on: &canvas)
        }
        zones.append((.game(n), x - 2, y - 2, w + 4, h + 4))
        y += h + 8
        let best = p.value.isEmpty ? "" : "best \(p.value)", how = p.note.isEmpty ? (p.code.isEmpty ? Console.about(p.text).words : "arrow keys and space") : p.note
        // The high score hangs in the corner of the screen, like in an arcade.
        if !isOn, !best.isEmpty { let long = font.width(best) + 8; canvas.block((x + w - long)..<(x + w), y0..<(y0 + 13), Color.mix(ink, Style.ink, 0.72)); font.write(best, x + w - long + 4, y0 + 3, 0xFFE38A, on: &canvas) }
        let all = lines(console?.trouble ?? how, inside, most: 2)
        if isOn {
            let tail = ["\(console?.score ?? 0)", best].filter { !$0.isEmpty }.joined(separator: " / ")
            font.write(tail, wide - Card.side - font.width(tail), y, strong, on: &canvas)
            font.write("esc: stop", Card.side, y, soft, on: &canvas)
        } else { for (n, l) in all.enumerated() { font.write(l, Card.side, y + n * 11, console?.trouble == nil ? soft : strong, on: &canvas) } }
        y += 7 + max(0, all.count - 1) * 11
    }

    // MARK: Drawing

    private var ink: UInt32 { spec.color == "paper" ? 0xFFFDF4 : Deck.lively(spec.ink) }
    private var isLight: Bool { Color.isLight(ink) }
    private var strong: UInt32 { isLight ? Style.ink : Style.paper }
    private var soft: UInt32 { Color.mix(ink, strong, isLight ? 0.66 : 0.7) }
    private var dark: UInt32 { Color.mix(ink, Style.ink, isLight ? 0.18 : 0.36) }
    private var font: PixelFont { .shared }

    private func measure() {
        let kept = canvas
        canvas = Canvas(width: 1, height: 1)
        high = walk() + Card.side
        canvas = kept
        if canvas.width != wide || canvas.height != high { canvas = Canvas(width: wide, height: max(1, min(high, 400))) }
    }

    /// Where the light part of the card is. The rest is its edge.
    private func draw() {
        canvas.clear()
        canvas.block(0..<wide, 0..<high, spec.color == "paper" ? 0xD8C9A6 : Color.mix(ink, Style.ink, 0.3), step: 2)
        canvas.block(0..<wide, 0..<(high - 2), ink, step: 2)
        _ = walk()
    }

    /// Small words that didn't fit where they had to be.
    private(set) var cut: [String] = []

    /// From top to bottom. Returns how far it got.
    private func walk() -> Int {
        zones = []; window = nil; gameWindow = nil; moves = false; ticks = false; cut = []
        var y = 9
        let x0 = Card.side
        if isFolded { return folded() }
        var left = x0
        if !now.icon.isEmpty { icon(now.icon, x0, y - 3); left += 17 }
        for (n, l) in lines(title, wide - Card.side - left - (isKept ? 12 : 0), most: 2).enumerated() { font.write(l, left, y + n * 11, soft, on: &canvas); if n > 0 { y += 11 } }
        if isKept { arrow(9) }
        y += 7
        for (n, p) in now.parts.enumerated() {
            let last = n > 0 ? now.parts[n - 1].kind : nil
            y += last == .divider || p.kind == .divider ? 6 : last == p.kind && [.progress, .counter].contains(p.kind) ? 6 : Card.gap
            part(n, p, &y)
        }
        return y + 2
    }

    /// The arrow in the corner: up to fold it, down to unfold it.
    private func arrow(_ y: Int) {
        let x = wide - Card.side - 7, c = hovered == .fold ? strong : soft
        for k in 0..<4 { let d = isFolded ? k : 3 - k; for v in 0..<2 { canvas.set(x + k, y + 1 + d + v, c); canvas.set(x + 6 - k, y + 1 + d + v, c) } }
        zones.append((.fold, x - 6, y - 7, 21, 21))
    }

    /// One line: what it's about, and what matters most on it.
    private func folded() -> Int {
        let x0 = Card.side, y = 9, right = wide - Card.side - (isKept ? 12 : 0)
        var left = x0
        if !now.icon.isEmpty { icon(now.icon, x0, y - 3); left += 17 }
        if isKept { arrow(y) }
        if hasLyrics { font.write(short(verse.song == nil ? title : verse.words, right - left), left, y, strong, on: &canvas); return y + 7 }
        let most = gist, value = short(most, (right - left) * 3 / 5), w = value.isEmpty ? 0 : font.width(value) + 6
        font.write(short(title, right - left - w), left, y, soft, on: &canvas)
        font.write(value, right - font.width(value), y, strong, on: &canvas)
        return y + 7
    }
    private var gist: String {
        for p in now.parts {
            switch p.kind {
            case .big: return p.text
            case .countdown: ticks = true; return Card.left(until: Fill.date(p.to) ?? clock, from: clock).joined(separator: " ")
            case .clock: ticks = true; return time(p.zone, clock)
            case .progress, .counter: return p.of.isEmpty || p.of == "100" ? p.value + (p.of.isEmpty ? p.unit : "%") : "\(p.value) / \(p.of)"
            case .checks: return "\(p.items.count(where: \.isDone)) / \(p.items.count)"
            case .game: return p.value.isEmpty ? "" : "best \(p.value)"
            case .agenda: ticks = true; let c = coming(clock); return c.isTomorrow ? "all done" : c.list.first { !$0.isAllDay }.map { Agenda.time($0.start) + " " + $0.title.lowercased() } ?? c.list.first?.title.lowercased() ?? ""
            default: continue
            }
        }
        return ""
    }

    private func part(_ n: Int, _ p: CardSpec.Part, _ y: inout Int) {
        let x0 = Card.side, right = wide - Card.side
        switch p.kind {
        case .big: big(p.text, unit: "", icon: p.icon, note: p.note, &y)
        case .countdown:
            ticks = true
            let l = Card.left(until: Fill.date(p.to) ?? clock, from: clock)
            big(l[0], unit: l.count > 1 ? l[1] : "", icon: p.icon, note: [p.text, p.note].filter { !$0.isEmpty }.joined(separator: " "), &y)
        case .clock: ticks = true; let t = time(p.zone, clock).split(separator: " ").map(String.init); big(t[0], unit: t.count > 1 ? t[1] : "", icon: p.icon, note: [p.text, p.note].filter { !$0.isEmpty }.joined(separator: " "), &y)
        case .text:
            let room = inside - (p.icon.isEmpty ? 0 : 17)
            if !p.icon.isEmpty { icon(p.icon, x0, y - 2) }
            for l in lines(p.text, room, most: 9) { font.write(l, right - room, y, strong, on: &canvas); y += 11 }
            for l in lines(p.note, room, most: 4) { font.write(l, right - room, y, soft, on: &canvas); y += 11 }
            y -= 4
        case .rows:
            let hasIcons = p.items.contains { !$0.icon.isEmpty }, indent = hasIcons ? 18 : 0
            for (i, t) in p.items.enumerated() {
                let hit = Hit.row(n, i), isLink = !t.ask.isEmpty || !t.open.isEmpty, high = (hasIcons ? 15 : 12) + (t.note.isEmpty ? 0 : hasIcons ? 6 : 10), isOver = isLink && hovered == hit
                if isOver { canvas.block((x0 - 4)..<(right + 4), (y - 3)..<(y + high - 3), dark) }
                if !t.icon.isEmpty { icon(t.icon, x0, y - 2 + (t.note.isEmpty ? 0 : 3)) }
                let ty = y + (hasIcons && t.note.isEmpty ? 1 : 0), room = right - x0 - indent, w = font.width(t.value), name = short(t.text, room - (w > 0 ? w + 10 : isLink ? 10 : 0)), end = font.write(name, x0 + indent, ty, strong, on: &canvas)
                if w > 0 {
                    // Dots lead the eye to the other side, like on a menu.
                    let from = right - w - 4
                    if end + 3 < from { for x in stride(from: from, through: end + 3, by: -4) { canvas.set(x, ty + 6, soft) } }
                    font.write(t.value, right - w, ty, strong, on: &canvas)
                } else if isLink { for k in 0..<4 { canvas.set(right - 5 + k, ty + k, isOver ? strong : soft); canvas.set(right - 5 + k, ty + 6 - k, isOver ? strong : soft) } }
                if !t.note.isEmpty { font.write(short(t.note, room), x0 + indent, ty + 10, soft, on: &canvas) }
                if isLink { zones.append((hit, x0 - 4, y - 3, right - x0 + 8, high)) }
                y += high
            }
            y -= hasIcons ? 4 : 5
        case .checks:
            for (i, t) in p.items.enumerated() {
                let hit = Hit.check(n, i), isOver = hovered == hit, c = t.isDone ? soft : strong, all = lines(t.text, right - x0 - 15, most: 2)
                // The box, and the tick that gets drawn in it.
                for a in 0..<9 { for b in 0..<9 where a == 0 || b == 0 || a == 8 || b == 8 { canvas.set(x0 + a, y - 1 + b, isOver ? strong : c) } }
                if t.isDone {
                    let k = struck.map { $0.hit == hit ? Int((age - $0.age) / 0.02) : 99 } ?? 99
                    for (m, d) in [(1, 3), (2, 4), (3, 5), (4, 4), (5, 3), (6, 2), (7, 1), (8, 0), (9, -1)].enumerated() where m <= k { for v in 0..<2 { canvas.set(x0 + d.0, y - 1 + d.1 + v, tick) } }
                } else if isOver { for d in [(3, 4), (4, 4), (5, 4)] { canvas.set(x0 + d.0, y - 1 + d.1, soft) } }
                for (k, l) in all.enumerated() {
                    let end = font.write(l, x0 + 15, y + k * 11, c, on: &canvas)
                    if t.isDone { for x in x0 + 14..<end { canvas.set(x, y + 4 + k * 11, soft) } }
                }
                let high = 14 + (all.count - 1) * 11
                zones.append((hit, x0 - 4, y - 4, right - x0 + 8, high))
                y += high
            }
            y -= 5
        case .columns:
            let w = Double(inside) / Double(p.items.count), hasIcons = p.items.contains { !$0.icon.isEmpty }, isRoomy = w >= 29, top = y
            for (i, t) in p.items.enumerated() {
                let mid = x0 + Int((Double(i) + 0.5) * w)
                func middle(_ all: String, _ y: Int, _ c: UInt32) { let s = short(all, Int(w)); if s != all { cut.append(all) }; font.write(s, mid - font.width(s) / 2, y, c, on: &canvas) }
                var v = top
                if p.items.contains(where: { !$0.text.isEmpty }) { middle(t.text, v, soft); v += 11 }
                if hasIcons { let k = isRoomy ? 2 : 1; if !t.icon.isEmpty { icon(t.icon, mid - 6 * k, v, k) }; v += 12 * k + 4 }
                if p.items.contains(where: { !$0.value.isEmpty }) { middle(t.value, v, strong); v += 11 }
                // "6° 51%" is two lines if there's no room for one.
                let notes = p.items.map { font.width($0.note) <= Int(w) ? [$0.note] : lines($0.note, Int(w), most: 2) }
                for k in 0..<(p.items.contains { !$0.note.isEmpty } ? notes.map(\.count).max() ?? 0 : 0) { if notes[i].indices.contains(k) { middle(notes[i][k], v, soft) }; v += 11 }
                y = max(y, v - 4)
            }
        case .bars: bars(p, &y)
        case .line: line(p, &y)
        case .progress:
            let v = Double(p.value) ?? 0, all = max(0.0001, Double(p.of) ?? 100), k = clamp(v / all) * grow(0.1, 0.7)
            let words = p.unit.isEmpty ? (all == 100 ? "\(CardSpec.plain(v.rounded()))%" : "\(p.value) / \(p.of)") : "\(p.value)\(p.unit)", w = font.width(words)
            font.write(short(p.text, inside - w - 8), x0, y, strong, on: &canvas)
            font.write(words, right - w, y, soft, on: &canvas)
            y += 11
            for x in 0..<inside where x % 4 != 3 { for d in 0..<6 { canvas.set(x0 + x, y + d, Double(x) < k * Double(inside) ? strong : dark) } }
            y += 6
        case .counter:
            let v = short(p.value, inside / 4), k = 2, wish = max(30, font.width(v) * k), all = Double(p.of) ?? 0
            // On a small card the words go on top.
            let isTight = inside - 42 - wish < 40, w = isTight ? inside - 34 : wish, words = lines(p.text, isTight ? inside : inside - 48 - w, most: isTight ? 1 : p.note.isEmpty && all == 0 ? 2 : 1), small = p.note.isEmpty ? all > 0 && !isTight ? "of \(p.of)" : "" : p.note
            if isTight { for l in words { font.write(l, x0, y, strong, on: &canvas); y += 12 }; if !small.isEmpty { font.write(short(small, inside), x0, y - 1, soft, on: &canvas); y += 11 } }
            let plus = right - 17, number = isTight ? x0 + 17 : plus - 4 - w, minus = isTight ? x0 : number - 4 - 17
            for (hit, x, isPlus) in [(Hit.less(n), minus, false), (.more(n), plus, true)] {
                let d = pressed == hit ? 1 : 0, c = hovered == hit ? strong : dark, s = hovered == hit ? ink : strong
                canvas.block(x..<(x + 17), (y + d)..<(y + 17 + d), c)
                for a in 0..<7 { canvas.set(x + 5 + a, y + 8 + d, s); if isPlus { canvas.set(x + 8, y + 5 + a + d, s) } }
                zones.append((hit, x - 3, y - 4, 23, 25))
            }
            font.write(v, number + (w - font.width(v) * k) / 2 + 1, y + 2, strong, on: &canvas, scale: k)
            if !isTight {
                for (i, l) in words.enumerated() { font.write(l, x0, y + (words.count == 1 && small.isEmpty ? 5 : 0) + i * 10, strong, on: &canvas) }
                if !small.isEmpty { font.write(short(small, minus - x0 - 6), x0, y + 10, soft, on: &canvas) }
            }
            y += 17
            // A block for every one of them.
            if all > 1, all <= 16 {
                y += 5
                let each = min(12, inside / Int(all))
                for i in 0..<Int(all) { for a in 0..<each - 2 { for b in 0..<6 { canvas.set(x0 + i * each + a, y + b, Double(i) < (Double(p.value) ?? 0) ? strong : dark) } } }
                y += 6
            }
        case .drawing:
            let w = p.rows[0].count, h = p.rows.count, k = max(1, min(inside / max(1, w), spec.size == .small ? 3 : 4, max(1, 96 / max(1, h)))), left = x0 + (inside - w * k) / 2
            // It gets painted, row by row.
            let seen = age > 1.4 || calm ? 999 : Int(age / 1.2 * Double(h)) + 1
            for (r, row) in p.rows.enumerated() where r < seen { for (c, dot) in row.enumerated() { if let color = Icons.paint[dot] { square(left + c * k, y + r * k, k, color) } } }
            y += h * k
        case .photos:
            let h = spec.size == .small ? 60 : spec.size == .medium ? 88 : 120
            canvas.block(x0..<right, y..<(y + h), dark)
            window = (x0, y, inside, h)
            if photos.isEmpty { let s = short(p.text, inside - 8); font.write(s, x0 + (inside - font.width(s)) / 2, y + h / 2 - 3, soft, on: &canvas) }
            zones.append((.photo(n), x0, y, inside, h))
            y += h
        case .lyrics:
            if let s = verse.song {
                let w = min(font.width(s.artist), inside / 2)
                font.write(short(s.title, inside - w - 8), x0, y, strong, on: &canvas)
                let a = short(s.artist, inside / 2); font.write(a, right - font.width(a), y, soft, on: &canvas)
            }
            y += 14
            verse.draw(on: &canvas, x: x0, y: y, room: inside, size: spec.size, strong: strong, soft: soft, dark: dark, ink: ink) { lines($0, $1, most: 3) }
            y += Verse.height(spec.size)
        case .agenda: agenda(&y)
        case .game: screen(n, p, &y)
        case .buttons:
            var x = x0
            for (i, t) in p.items.enumerated() {
                let words = short(t.text, inside - 12), w = font.width(words) + 13, hit = Hit.button(n, i)
                if x + w > right, x > x0 { x = x0; y += 21 }
                let d = pressed == hit ? 1 : 0
                canvas.block(x..<(x + w), (y + d)..<(y + 17 + d), hovered == hit ? Color.mix(strong, ink, 0.2) : strong)
                font.write(words, x + 7, y + 5 + d, ink == strong ? soft : ink, on: &canvas)
                zones.append((hit, x - 2, y - 2, w + 4, 21))
                x += w + 5
            }
            y += 17
        case .divider: for x in stride(from: x0, to: right, by: 4) { canvas.set(x, y, soft); canvas.set(x + 1, y, soft) }; y += 1
        }
    }

    private var tick: UInt32 { [14, 15, 16, 17].contains(Style.inks.firstIndex(of: spec.ink) ?? 0) ? strong : isLight ? 0x24613A : 0x58C93B }

    /// How far something has grown, a moment after the card got here.
    private func grow(_ from: Double, _ to: Double) -> Double { calm ? 1 : seg(age, from + 0.25, to + 0.25, .easeOut) }

    private func square(_ x: Int, _ y: Int, _ k: Int, _ c: UInt32) { for a in 0..<k { for b in 0..<k { canvas.set(x + a, y + b, c) } } }

    private func pictures(_ name: String) -> [[String]]? { spec.art[name.lowercased()].map { [$0] } ?? Icons.find(name) }
    /// Most are twelve blocks wide. What the frog paints itself can be sixteen.
    private func blocks(_ name: String) -> Int { pictures(name)?.first.map { max($0.count, $0.map(\.count).max() ?? 0) > 12 ? 16 : 12 } ?? 12 }

    /// A picture in the middle of its place, with a dark line around it so it stands out on every colour.
    private func icon(_ name: String, _ x: Int, _ y: Int, _ k: Int = 1, place: Int = 12) {
        guard let all = pictures(name), let first = all.first else { return }
        if all.count > 1 { moves = true }
        let rows = all[(calm ? 0 : Int(age / 0.42)) % all.count], w = first.map(\.count).max() ?? 0, h = first.count, size = place * k, k = max(w, h) > place ? max(1, size / 16) : k
        let x = x + (size - w * k) / 2, y = y + (size - h * k) / 2, grid = rows.map(Array.init), edge = Color.mix(ink, Style.ink, isLight ? 0.5 : 0.62)
        func has(_ c: Int, _ r: Int) -> Bool { grid.indices.contains(r) && grid[r].indices.contains(c) && Icons.paint[grid[r][c]] != nil }
        for r in -1...h { for c in -1...w {
            let at = (x + c * k, y + r * k)
            if has(c, r) { square(at.0, at.1, k, Icons.paint[grid[r][c]]!) } else if has(c - 1, r) || has(c + 1, r) || has(c, r - 1) || has(c, r + 1) { square(at.0, at.1, k, edge) }
        } }
    }

    private func big(_ text: String, unit: String, icon name: String, note: String, _ y: inout Int) {
        let x0 = Card.side, top = y, place = blocks(name), scale = name.isEmpty ? 0 : spec.size == .small || place > 12 ? 2 : 3
        let wide = place * scale + (scale > 0 ? 6 : 0), room = inside - wide, most = spec.size == .small ? 3 : 4
        // As big as it fits. If the unit is in the way, that goes below.
        func fits(_ extra: Int) -> Int { stride(from: most, to: 1, by: -1).first { font.width(text) * $0 + extra <= room } ?? 1 }
        let isBelow = !unit.isEmpty && fits(font.width(unit) + 5) < fits(0), small = unit.isEmpty || isBelow ? 0 : font.width(unit) + 5, k = fits(small), note = [isBelow ? unit : "", note].filter { !$0.isEmpty }.joined(separator: " ")
        let words = k == 1 ? lines(text, room, most: 3) : [text]
        for (n, l) in words.enumerated() { font.write(l, x0, y + n * 11, strong, on: &canvas, scale: k) }
        if small > 0 { font.write(unit, x0 + font.width(text) * k + 5, y + 7 * k - 7, strong, on: &canvas) }
        y += 7 * k + (words.count - 1) * 11
        if !note.isEmpty { y += 6; for l in lines(note, y - top > place * scale ? inside : room, most: 3) { font.write(l, x0, y, strong, on: &canvas); y += 11 }; y -= 4 }
        if scale > 0 { icon(name, Card.side + inside - place * scale, top - (spec.size == .small ? 0 : 2), scale, place: place); y = max(y, top + place * scale - 2) }
    }

    private func bars(_ p: CardSpec.Part, _ y: inout Int) {
        let v = p.values.map { Double($0) ?? 0 }, high = max(0, v.max() ?? 0), low = min(0, v.min() ?? 0), n = v.count, all = max(0.0001, high - low)
        let pitch = Double(inside) / Double(n), w = max(1, min(22, Int(pitch) - (pitch > 8 ? 3 : pitch > 3 ? 1 : 0))), x0 = Card.side
        if !p.text.isEmpty { font.write(short(p.text, inside), x0, y, strong, on: &canvas); y += 12 }
        let names = v.map { amount($0) + p.unit }, hasNames = names.allSatisfy { font.width($0) <= Int(pitch) - 1 } && low == 0, h = spec.size == .wide ? 46 : 36
        if hasNames { y += 10 }
        let zero = y + Int((Double(h) * high / all).rounded()), best = v.firstIndex(of: v.max() ?? 0)
        for (i, value) in v.enumerated() {
            let mid = x0 + Int((Double(i) + 0.5) * pitch), k = grow(0.03 * Double(i), 0.03 * Double(i) + 0.45), t = Int((Double(h) * abs(value) / all * k).rounded()), left = mid - w / 2
            for d in 0..<max(1, t) { for x in 0..<w { canvas.set(left + x, value >= 0 ? zero - 1 - d : zero + d, i == best ? strong : soft) } }
            if hasNames, k > 0.5 { font.write(names[i], mid - font.width(names[i]) / 2, zero - max(1, t) - 10, i == best ? strong : soft, on: &canvas) }
        }
        y += h
        if low < 0 { for x in x0..<x0 + inside { canvas.set(x, zero, dark) } }
        labels(p.labels, pitch, &y)
    }

    private func labels(_ all: [String], _ pitch: Double, _ y: inout Int) {
        guard !all.isEmpty else { return }
        y += 5
        let x0 = Card.side
        if all.allSatisfy({ font.width($0) <= Int(pitch) - 1 }) { for (i, l) in all.enumerated() { font.write(l, x0 + Int((Double(i) + 0.5) * pitch) - font.width(l) / 2, y, soft, on: &canvas) } } else {
            // They don't all fit. So only every so many, or just the first and the last.
            let most = Double(all.map { font.width($0) }.max() ?? 1) + 5, skip = Int((most / pitch).rounded(.up))
            if all.count / skip >= 3 { for i in stride(from: 0, to: all.count, by: skip) { let x = x0 + Int((Double(i) + 0.5) * pitch) - font.width(all[i]) / 2; if x + font.width(all[i]) <= x0 + inside + 2 { font.write(all[i], max(x0, x), y, soft, on: &canvas) } } } else {
                font.write(short(all[0], inside / 2 - 3), x0, y, soft, on: &canvas)
                let l = short(all[all.count - 1], inside / 2 - 3)
                font.write(l, x0 + inside - font.width(l), y, soft, on: &canvas)
            }
        }
        y += 7
    }

    private func line(_ p: CardSpec.Part, _ y: inout Int) {
        let v = p.values.map { Double($0) ?? 0 }, high = v.max() ?? 1, low = v.min() ?? 0, all = high - low, h = spec.size == .wide ? 46 : 34, x0 = Card.side
        if !p.text.isEmpty { font.write(short(p.text, inside), x0, y, strong, on: &canvas); y += 12 }
        // How high and how low it goes, on the right.
        let top = amount(high) + p.unit, bottom = amount(low) + p.unit, side = max(font.width(top), font.width(bottom)) + 6, wide = inside - side, seen = Int(Double(wide) * grow(0, 1.0))
        func height(_ x: Int) -> Int { let at = Double(x) / Double(max(1, wide - 1)) * Double(v.count - 1), i = min(v.count - 2, Int(at)), k = at - Double(i); return all == 0 ? h / 2 : Int(((v[i] * (1 - k) + v[i + 1] * k - low) / all * Double(h - 3)).rounded()) }
        var last = height(0)
        for x in 0..<max(1, seen) {
            let t = height(x), from = min(t, last), to = max(t, last)
            for d in 0..<from where (x + d) % 2 == 0 { canvas.set(x0 + x, y + h - 1 - d, dark) }
            for d in from...to { for e in 0..<2 { canvas.set(x0 + x, y + h - 2 - d - e + 1, strong) } }
            last = t
        }
        if seen >= wide - 1 { let t = height(wide - 1); for a in -1..<3 { for b in -1..<3 { canvas.set(x0 + wide - 2 + a, y + h - 2 - t + b, strong) } } }
        font.write(top, x0 + inside - font.width(top), y - 2, soft, on: &canvas)
        if all > 0 { font.write(bottom, x0 + inside - font.width(bottom), y + h - 8, soft, on: &canvas) }
        y += h
        if p.labels.count > 1 { var l = p.labels; if l.count != v.count { l = [l[0], l[l.count - 1]] }; y += 5; font.write(short(l[0], wide / 2), x0, y, soft, on: &canvas); let e = short(l[l.count - 1], wide / 2); font.write(e, x0 + wide - font.width(e), y, soft, on: &canvas); y += 7 }
    }

    // MARK: Words

    private func amount(_ v: Double) -> String { abs(v) >= 10_000 ? Fill.write("short", String(v), isNight: false) : abs(v) >= 100 || v == v.rounded() ? String(Int(v.rounded())) : String(format: abs(v) < 1 ? "%.2f" : "%.1f", v) }

    private func short(_ s: String, _ room: Int) -> String {
        guard font.width(s) > room else { return s }
        var s = s
        while !s.isEmpty, font.width(s) > room - 5 { s.removeLast() }
        return s.trimmingCharacters(in: .whitespaces) + ".."
    }

    private func lines(_ text: String, _ room: Int, most: Int) -> [String] {
        guard !text.isEmpty else { return [] }
        var out = [""]
        for word in text.split(separator: " ") {
            var word = String(word)
            let more = out[out.count - 1].isEmpty ? word : out[out.count - 1] + " " + word
            if font.width(more) <= room { out[out.count - 1] = more; continue }
            if !out[out.count - 1].isEmpty { out.append("") }
            // A word that's longer than the card.
            while font.width(word) > room { var k = word; while font.width(k) > room, k.count > 1 { k.removeLast() }; out[out.count - 1] = k; out.append(""); word = String(word.dropFirst(k.count)) }
            out[out.count - 1] = word
        }
        if out.count > most { out = Array(out.prefix(most)); out[most - 1] = short(out[most - 1] + " ....", room) }
        return out
    }

    private func time(_ zone: String, _ now: Date) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        if let z = TimeZone(identifier: zone) { style.timeZone = z }
        return now.formatted(style).lowercased().replacingOccurrences(of: "\u{202F}", with: " ")
    }

    /// 12 days, or 03:12:44.
    static func left(until: Date, from: Date) -> [String] {
        let s = until.timeIntervalSince(from)
        guard s > 0 else { return s > -86400 ? ["now!"] : ["over"] }
        // Days are nights to sleep, not blocks of 24 hours.
        let c = Calendar.current, days = c.dateComponents([.day], from: c.startOfDay(for: from), to: c.startOfDay(for: until)).day ?? 0
        if days >= 2 || s >= 86400 { return [String(max(1, days)), days == 1 ? "day" : "days"] }
        let t = Int(s.rounded(.up))
        return [t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)]
    }
}

extension PixelFont {
    /// The same letters, with bigger pixels.
    func write(_ text: String, _ x: Int, _ y: Int, _ color: UInt32, on canvas: inout Canvas, scale k: Int, rows: Range<Int> = -9999..<9999) {
        guard k > 1 else { write(text, x, y, color, on: &canvas, rows: rows); return }
        var x = x
        for c in text { let g = self[c]; for d in g.dots { for a in 0..<k { for b in 0..<k where rows.contains(y + d.y * k + b) { canvas.set(x + d.x * k + a, y + d.y * k + b, color) } } }; x += g.width * k }
    }
}
