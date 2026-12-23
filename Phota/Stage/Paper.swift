import AppKit
import Metal
import QuickLookThumbnailing
import simd

/// The sheet of paper the frog talks on. It comes out of its mouth like a balloon in a comic, and grows with what it has
/// to say. The same paper is its notebook, and the page that asks for your yes.
final class Paper {
    enum Kind { case talk, terms, book, saw, tricks, setup, settings }
    enum Block {
        case title(String), yours(String), text(String), small(String), heading(String), note(Int, String), things(Range<Int>), card(Int), gap(Int)
        /// A step with its number, that you can cross out. And a line you can click, with a little sign in front of it.
        case step(Int, Int, String), row(Int, String, String, Mark, tag: String, erases: Bool = false)
        /// Keys of a keyboard, one of them chosen. If there are more of these, their numbers go on.
        case caps([String], Int)
        /// One long key with all the choices next to each other. And steps that go up, filled as far as you chose. Their numbers go on too.
        case choice([String], Int), steps([String], Int)
        /// A heading with a little picture in front of it, below a line.
        case part(String, String)
    }
    enum Mark { case play, done, todo }
    struct Button: Equatable { var id: String; var title: String; var isMain = false }
    /// Something at the bottom that needs your answer. It doesn't scroll away.
    struct Foot { var title = ""; var words = ""; var detail = ""; var buttons: [Button] }
    enum Hit: Equatable { case button(String), thing(Int), card(Int, Card.Hit), note(Int), row(Int), cap(Int), paper }

    /// A file or a link, as a card you can pick up.
    struct Thing {
        enum Art { case waiting, picture(MTLTexture, aspect: Double, isIcon: Bool), folder, link }
        var path: String?
        var link: URL?
        /// One of your photos, by its number.
        var photo: Int?
        var name: String
        var note: String
        fileprivate(set) var art = Art.waiting
        fileprivate var out = Spring(0, response: 0.46, damping: 0.72), lift = Spring(0, response: 0.2), start = 0.0, sharp = 0.0, from = CGPoint.zero
    }

    /// A card the frog made, lying on the paper.
    private struct Slip { var card: Card, out = Spring(0, response: 0.5, damping: 0.68), dip = Spring(0, response: 0.24, damping: 0.4), from = CGPoint.zero }

    private struct Run { var text: String, x: Int, color: UInt32 }
    private enum Keys { case caps, choice, steps }
    private struct Line { var y: Int, height = 12, runs: [Run] = [], letters = 0, note: Int? = nil, things: Range<Int>? = nil, card: Int? = nil, isBullet = false, isCode = false, isRuled = false, isFirst = false, row: Int? = nil, mark: Mark? = nil, tag = "", erases = false, caps: [(name: String, x: Int, w: Int, n: Int, isChosen: Bool)] = [], keys = Keys.caps, icon: String? = nil }

    static let unit = 2.0
    private static let side = 12, top = 10, across = 4, card = (w: 70, h: 78, picture: 50, gap: 6), most = 330
    private static let red: UInt32 = 0xB3263A, blue: UInt32 = 0x2F4FA8, faded: UInt32 = 0x7A7058, shade: UInt32 = 0xE9DDBB

    private let renderer: Renderer, font = PixelFont.shared
    private(set) var isOpen = false, kind = Kind.talk
    var calm = false
    /// A dark edge around it, for when it lies on top of something else. And how much of the screen it may take.
    var hasEdge = false, tallest = Double.infinity
    /// Reads one of your photos.
    var photo: (Int) async -> CGImage? = { _ in nil }
    private(set) var things: [Thing] = []
    private var slips: [Slip] = []
    /// The card that just left the paper, on its way home.
    var gone: Card?
    /// Keeps the photos on a card coming.
    var photos: (Card, Double) -> Bool = { _, _ in false }
    var foot: Foot? { didSet { layFoot(); isStale = true } }
    /// Dots that say it's busy, and with what. Nil if it isn't.
    var busy: String? {
        didSet {
            guard busy != oldValue else { return }
            isStale = true
            // If only the end changes, it doesn't type all of it again.
            if let busy, let oldValue, !oldValue.isEmpty, busy.commonPrefix(with: oldValue).count * 2 > oldValue.count { return }
            busySince = now
        }
    }

    /// The chosen key goes down when you press the real one.
    var isCapDown = false { didSet { if isCapDown != oldValue { isStale = true } } }

    private var blocks: [Block] = [], words = "", hasLive = false
    /// A talk with the settings on top of it. It goes on below, and it's all still there when you're done.
    private struct Under { var blocks: [Block], words: String, hasLive: Bool, things: [Thing], slips: [Slip], foot: Foot?, shown: Double, scroll: Double }
    private var under: Under?
    var isCovered: Bool { under != nil }
    func uncover(busy: String?) {
        guard let u = under else { return }
        under = nil; kind = .talk
        (blocks, words, hasLive, things, slips) = (u.blocks, u.words, u.hasLive, u.things, u.slips)
        foot = u.foot; self.busy = busy
        lay()
        shown = u.shown; scroll = u.scroll
        for n in things.indices { if case .waiting = things[n].art { load(n) } }
    }
    private var lines: [Line] = [], start = 0, live = 0, footLines: [Line] = [], footHeight = 0, buttons: [(button: Button, x: Int, y: Int, w: Int)] = []
    private var shown = 0.0, total = 0, scroll = 0.0
    private var w = Spring(0, response: 0.34, damping: 0.72), h = Spring(0, response: 0.34, damping: 0.72), nudge = Spring(0, response: 0.24, damping: 0.4)
    private var screen = CGSize.zero, anchor = CGPoint.zero
    private var now = 0.0, busySince = 0.0, isStale = true, hovered: Hit?, wasDotted = 0
    private var canvas = Canvas(width: 8, height: 8)
    /// The letters that just appeared, so the frog can say them.
    var onLetter: (Character) -> Void = { _ in }

    init(renderer: Renderer) { self.renderer = renderer }

    // MARK: What's on it

    func open(_ kind: Kind, from anchor: CGPoint, _ blocks: [Block] = [], foot: Foot? = nil) {
        if kind != .settings { under = nil } else if isOpen, self.kind == .talk { under = Under(blocks: self.blocks, words: words, hasLive: hasLive, things: things, slips: slips, foot: self.foot, shown: shown, scroll: scroll) }
        if !isOpen || self.kind != kind { self.blocks = []; things = []; slips = []; words = ""; hasLive = false; scroll = 0; busy = nil }
        self.kind = kind; self.anchor = anchor
        isOpen = true; gone = nil
        if kind != .talk { self.blocks = blocks; live = .max }
        self.foot = foot
        lay()
        if kind != .talk { shown = Double(total); start = 0 }
    }

    /// New words of yours. What was said before is still there if you scroll up.
    func begin(_ question: String) {
        close(words)
        blocks.append(.yours(question))
        if blocks.count > 60 { blocks.removeFirst(blocks.count - 60) }
        words = ""; hasLive = true; shown = 0; foot = nil
        busy = ""
        lay()
        scroll = Double(start)
    }

    private func close(_ words: String) {
        guard hasLive else { return }
        hasLive = false
        // The cards came first, but they belong below the words.
        let cards = blocks.lastIndex { switch $0 { case .things, .card: true; default: false } }, mine = blocks.lastIndex { if case .yours = $0 { true } else { false } }
        if !words.isEmpty { if let cards, let mine, cards > mine { blocks.insert(.text(words), at: mine + 1) } else { blocks.append(.text(words)) } }
    }

    func say(_ more: String) { if under != nil { under!.words += more } else { words += more; lay() } }
    /// What it says now is a new part of the answer.
    func part() { if let u = under { if !u.words.isEmpty, !u.words.hasSuffix("\n") { under!.words += "\n\n" } } else if !words.isEmpty, !words.hasSuffix("\n") { words += "\n\n" } }
    /// Something it says itself, without thinking about it.
    func tell(_ all: String) { words = all; lay() }
    var isEmpty: Bool { words.isEmpty }
    /// Everything that's on it, for someone who listens instead of looks.
    var read: String {
        guard kind != .talk else { return words.replacingOccurrences(of: "**", with: "") }
        return blocks.compactMap { switch $0 { case .title(let t), .yours(let t), .text(let t), .small(let t), .heading(let t), .part(_, let t), .note(_, let t): t.replacingOccurrences(of: "**", with: ""); case .step(_, let n, let t): "\(n). \(t)"; case .things, .card, .gap, .row, .caps, .choice, .steps: nil } }.joined(separator: "\n")
    }
    /// There's more than fits.
    var hasMore: Bool { content - Int(scroll) > room }
    /// All words are out.
    var isTold: Bool { shown >= Double(total) }

    func show(_ new: [Thing], from mouth: CGPoint) {
        let first = things.count
        for (n, t) in new.enumerated() {
            var t = t
            t.start = now + (calm ? 0 : 0.10 * Double(n)); t.from = mouth
            if calm { t.out.jump(to: 1) }
            things.append(t)
            load(first + n)
        }
        blocks.append(.things(first..<things.count))
        lay()
    }

    /// A card the frog made. If it's on here already since your last question, it only has something new on it.
    func put(_ c: Card, from p: CGPoint) {
        let mine = blocks.lastIndex { if case .yours = $0 { true } else { false } } ?? 0
        c.appear()
        if let n = blocks[min(mine, blocks.count)...].firstIndex(where: { if case .card(let k) = $0 { slips[k].card === c } else { false } }), case .card(let k) = blocks[n] {
            slips[k].dip.speed += calm ? 0 : 90
        } else {
            // It isn't in two places at once.
            blocks.removeAll { if case .card(let k) = $0 { slips[k].card === c } else { false } }
            var s = Slip(card: c, from: p)
            if calm { s.out.jump(to: 1) } else { s.out.goal = 1 }
            slips.append(s)
            blocks.append(.card(slips.count - 1))
        }
        lay()
    }
    /// The cards on it, for someone who listens.
    var cards: [(n: Int, card: Card)] { lines.compactMap { l in l.card.map { ($0, slips[$0].card) } } }
    func card(_ n: Int) -> Card { slips[n].card }
    func frame(of c: Card) -> CGRect? { slips.lastIndex { $0.card === c }.flatMap(slot) }
    func frame(ofCard n: Int, _ hit: Card.Hit) -> CGRect {
        guard let r = slot(n), let z = slips[n].card.frame(of: hit) else { return .zero }
        let p = CGRect(x: r.minX + Double(z.x) * Paper.unit, y: r.minY + Double(z.y) * Paper.unit, width: Double(z.w) * Paper.unit, height: Double(z.h) * Paper.unit).intersection(window)
        return p.isNull ? .zero : p
    }

    func has(_ button: String) -> Bool { foot?.buttons.contains { $0.id == button } ?? false }

    func close() { isOpen = false; under = nil; foot = nil; busy = nil }
    /// Unfolds it again, with everything that was on it.
    func reopen() { isOpen = true; gone = nil; lay(); scroll = Double(start) }

    func resize(_ size: CGSize, anchor: CGPoint) { screen = size; self.anchor = anchor; if isOpen { lay() } }
    func move(to anchor: CGPoint) { self.anchor = anchor; isStale = true }

    // MARK: Setting the type

    private var wide: Int { min(Paper.most, Int((screen.width - 60) / Paper.unit)) }
    private var inside: Int { wide - 2 * Paper.side - ([.book, .saw].contains(kind) ? 10 : 0) }

    private func lay() {
        var y = 0, keys = 0
        let before = start, wasThere = scroll == Double(start)
        lines = []; total = 0; start = 0; live = .max
        let last = blocks.lastIndex { if case .yours = $0 { true } else { false } }
        for (n, b) in blocks.enumerated() {
            if n == last { if y > 0 { y += 14 }; start = y }
            switch b {
            case .title(let t): set(t, Style.ink, &y, isTitle: true); y += 5
            case .yours(let t): set(t.count > 160 ? t.prefix(158) + "..." : t, Paper.faded, &y); y += 4
            case .small(let t): set(t, Paper.faded, &y)
            case .heading(let t): set(t, Paper.red, &y); y += 1
            case .text(let t): markdown(t, &y); y += 3
            case .note(let id, let t): let first = lines.count; set(t, Style.ink, &y, indent: 9); for k in first..<lines.count { lines[k].note = id; lines[k].isBullet = k == first; lines[k].isFirst = k == first; lines[k].isRuled = true }; y += 4
            case .step(let id, let number, let t):
                let first = lines.count
                set(t, Style.ink, &y, indent: 17)
                for k in first..<lines.count { lines[k].note = id; lines[k].isFirst = k == first; lines[k].isRuled = true }
                lines[first].runs.insert(Run(text: "\(number)", x: number > 9 ? 0 : 5, color: Paper.red), at: 0)
                y += 4
            case .row(let id, let title, let note, let mark, let tag, let erases):
                let first = lines.count
                y += 3
                wrap([(title, Style.ink)], &y, indent: 17, room: inside - font.width(tag) - 28)
                if !note.isEmpty { wrap([(note, Paper.faded)], &y, indent: 17, room: inside - 20) }
                for k in first..<lines.count { lines[k].row = id; lines[k].isFirst = k == first; lines[k].isRuled = true }
                (lines[first].mark, lines[first].tag, lines[first].erases) = (mark, tag, erases)
                y += 5
            case .caps(let names, let chosen):
                var x = 0, line = Line(y: y + 2, height: 27)
                for (k, n) in names.enumerated() {
                    let w = font.width(n) + 16
                    line.caps.append((n, x, w, keys + k, k == chosen)); x += w + 7
                }
                keys += names.count
                lines.append(line); y += 33
            case .choice(let names, let chosen), .steps(let names, let chosen):
                let isSteps = if case .steps = b { true } else { false }
                var line = Line(y: y + 2, height: isSteps ? 30 : 24)
                line.keys = isSteps ? .steps : .choice
                for (k, n) in names.enumerated() { let x = inside * k / names.count; line.caps.append((n, x, inside * (k + 1) / names.count - x, keys + k, k == chosen)) }
                keys += names.count
                lines.append(line); y += line.height + 6
            case .part(let icon, let t):
                let first = lines.count
                y += 12
                set(t, Paper.red, &y, indent: 18)
                lines[first].icon = icon; y += 4
            case .gap(let k): y += k
            case .things(let r): if !(hasLive && n > last ?? 0) { cards(r, &y) }
            case .card(let k): if !(hasLive && n > last ?? 0) { slip(k, &y) }
            }
            // What's being said right now comes after your question, and before the cards.
            if n == last, hasLive {
                live = lines.count
                let before = total
                markdown(words, &y)
                total -= before
                if !words.isEmpty { y += 3 }
                for b in blocks[(n + 1)...] { if case .things(let r) = b { cards(r, &y) } else if case .card(let k) = b { slip(k, &y) } }
            }
        }
        // What's above can get shorter, but what you look at stays where it is.
        if start != before, wasThere { scroll = Double(start) }
        if live == .max { total = lines.reduce(0) { $0 + $1.letters }; shown = Double(total) }
        isStale = true
    }

    private func slip(_ k: Int, _ y: inout Int) {
        y += 2
        lines.append(Line(y: y, height: slips[k].card.high, card: k))
        y += slips[k].card.high + 7
    }

    private func cards(_ r: Range<Int>, _ y: inout Int) {
        y += 3
        for row in stride(from: r.lowerBound, to: r.upperBound, by: Paper.across) {
            lines.append(Line(y: y, height: Paper.card.h, things: row..<min(row + Paper.across, r.upperBound)))
            y += Paper.card.h + 5
        }
    }

    private typealias Bit = (text: String, color: UInt32)

    /// **bold**, `code`, lists and blocks of code. That's all it needs.
    private func markdown(_ text: String, _ y: inout Int) {
        var isCode = false
        for raw in text.trimmingCharacters(in: .newlines).split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw), bare = line.trimmingCharacters(in: .whitespaces)
            if bare.hasPrefix("```") { isCode.toggle(); y += 2; continue }
            if isCode { set(line.replacingOccurrences(of: "\t", with: "  "), Paper.blue, &y, indent: 5, isCode: true); continue }
            if bare.isEmpty { y += 6; continue }
            let depth = min(3, (line.count - line.drop { $0 == " " }.count) / 2)
            if bare.hasPrefix("- ") || bare.hasPrefix("* ") || bare.hasPrefix("• ") {
                let first = lines.count
                wrap(bits(String(bare.dropFirst(2))), &y, indent: 9 + depth * 9)
                if lines.indices.contains(first) { lines[first].isBullet = true }
            } else if let dot = bare.firstIndex(of: "."), bare[..<dot].allSatisfy(\.isNumber), dot != bare.startIndex, bare[dot...].hasPrefix(". ") {
                let first = lines.count
                wrap(bits(String(bare[bare.index(dot, offsetBy: 2)...])), &y, indent: max(13, font.width(String(bare[...dot])) + 4) + depth * 9)
                if lines.indices.contains(first) { lines[first].runs.insert(Run(text: String(bare[...dot]), x: depth * 9, color: Paper.red), at: 0) }
            } else if bare.hasPrefix("#") {
                wrap([(bare.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces), Paper.red)], &y)
            } else { wrap(bits(bare), &y) }
        }
    }

    private func bits(_ s: String) -> [Bit] {
        var out: [Bit] = [], now = "", isBold = false, isCode = false, rest = Substring(s)
        func flush() { if !now.isEmpty { out.append((now, isCode ? Paper.blue : isBold ? Paper.red : Style.ink)); now = "" } }
        while let c = rest.first {
            if c == "`" { flush(); isCode.toggle(); rest.removeFirst() } else if !isCode, rest.hasPrefix("**") { flush(); isBold.toggle(); rest.removeFirst(2) } else { now.append(c); rest.removeFirst() }
        }
        flush()
        return out
    }

    private func set(_ text: String, _ color: UInt32, _ y: inout Int, indent: Int = 0, isTitle: Bool = false, isCode: Bool = false) {
        let first = lines.count
        for part in text.split(separator: "\n", omittingEmptySubsequences: false) { wrap([(String(part), color)], &y, indent: indent, keepsSpaces: isCode) }
        if isCode { for k in first..<lines.count { lines[k].isCode = true } }
    }

    private func wrap(_ bits: [Bit], _ y: inout Int, indent: Int = 0, keepsSpaces: Bool = false, room: Int? = nil) {
        let room = (room ?? inside) - indent
        var line = Line(y: y), x = 0
        func next() { lines.append(line); total += line.letters; y += line.height; line = Line(y: y); x = 0 }
        func put(_ s: String, _ color: UInt32) {
            if let k = line.runs.indices.last, line.runs[k].color == color { line.runs[k].text += s } else { line.runs.append(Run(text: s, x: indent + x, color: color)) }
            x += s.reduce(0) { $0 + font[$1].width }
            line.letters += s.count
        }
        // Words, with the spaces in between as pieces of their own. A word can have more than one color: "**hello**!" stays together.
        var pieces: [[Bit]] = []
        for (text, color) in bits {
            for c in text {
                if let last = pieces.last?.last, (last.text.last == " ") == (c == " ") {
                    let k = pieces.count - 1
                    if last.color == color { pieces[k][pieces[k].count - 1].text.append(c) } else { pieces[k].append((String(c), color)) }
                } else { pieces.append([(String(c), color)]) }
            }
        }
        for p in pieces {
            let long = p.reduce(0) { $0 + font.width($1.text) }
            if p[0].text.first == " " { if x > 0 || keepsSpaces { for b in p { put(b.text, b.color) } }; continue }
            if x + long > room, x > 0 { next() }
            if long <= room { for b in p { put(b.text, b.color) }; continue }
            for b in p { for c in b.text { if x + font[c].width > room { next() }; put(String(c), b.color) } }
        }
        next()
    }

    private func layFoot() {
        footLines = []; buttons = []; footHeight = 0
        guard let foot else { return }
        let kept = (lines, total)
        lines = []
        var y = 8
        if !foot.title.isEmpty { set(foot.title, Style.ink, &y); y += 1 }
        if !foot.words.isEmpty { set(foot.words, Paper.red, &y); y += 1 }
        if !foot.detail.isEmpty {
            let first = lines.count
            set(foot.detail, Paper.faded, &y)
            // You should see what you say yes to. Only something really long shows its beginning.
            let most = 12
            if lines.count > first + most { lines.removeSubrange((first + most)...); lines[first + most - 1].runs.append(Run(text: " ...", x: 0, color: Paper.faded)); let l = lines[first + most - 1]; lines[first + most - 1].runs[l.runs.count - 1].x = l.runs.dropLast().map { $0.x + font.width($0.text) }.max() ?? 0; y = l.y + 12 }
        }
        footLines = lines
        (lines, total) = kept
        if !footLines.isEmpty { y += 4 }
        var x = 0
        for b in foot.buttons { let w = font.width(b.title) + 18; if x + w > inside, x > 0 { x = 0; y += 22 }; buttons.append((b, x, y, w)); x += w + 6 }
        footHeight = y + 18
    }

    // MARK: Where it is

    /// How much room there is for what scrolls, in its own pixels.
    private var room: Int { max(40, Int((min(tallest, anchor.y - 34)) / Paper.unit) - 2 * Paper.top - footHeight) }
    private var content: Int {
        var y = 0, letters = 0
        for (n, l) in lines.enumerated() {
            if n >= live, l.things == nil, l.card == nil { if Double(letters) >= shown, letters > 0 || shown == 0 { continue }; letters += l.letters }
            if l.things != nil, n >= live, !isTold, !calm { continue }
            y = max(y, l.y + l.height)
        }
        return y + (busy != nil ? 13 : 0)
    }
    private var visible: Int { max(12, min(room, content - Int(scroll))) }
    private var farthest: Double { Double(max(start, content - room)) }

    private var wanted: (w: Double, h: Double) {
        guard isOpen else { return (0, 0) }
        var widest = 26
        // A serious question gets the whole paper. A button only needs itself.
        if kind != .talk || foot.map({ !($0.words + $0.detail).isEmpty }) ?? false { widest = wide - 2 * Paper.side } else {
            widest = max(widest, buttons.map { $0.x + $0.w }.max() ?? 0, footLines.flatMap(\.runs).map { $0.x + font.width($0.text) }.max() ?? 0)
            var letters = 0
            for l in lines where l.y + l.height > Int(scroll) { if let k = l.card { widest = max(widest, slips[k].card.wide) } }
            for (n, l) in lines.enumerated() where l.card == nil && l.y + l.height > Int(scroll) {
                if n >= live, l.things == nil { if Double(letters) >= shown { break }; letters += l.letters }
                widest = max(widest, l.things.map { $0.count * (Paper.card.w + Paper.card.gap) - Paper.card.gap } ?? l.runs.map { $0.x + font.width($0.text) }.max() ?? 0)
            }
            if let busy { widest = max(widest, 24 + (busy.isEmpty ? 0 : font.width(fit(busy)) + 4)) }
        }
        return (Double(widest + 2 * Paper.side), Double(visible + 2 * Paper.top + footHeight))
    }

    /// One line, not more.
    private func fit(_ s: String) -> String {
        guard font.width(s) > inside - 30 else { return s }
        var s = s
        while font.width(s) > inside - 40, !s.isEmpty { s.removeLast() }
        return s + "..."
    }

    var isBusy: Bool { isOpen || h.value > 1 }
    var frame: CGRect {
        let u = Paper.unit, width = (w.value * u).rounded(), height = (h.value * u).rounded(), x = clamp(anchor.x, width / 2 + 12, max(width / 2 + 12, screen.width - width / 2 - 12))
        return CGRect(x: (x - width / 2).rounded(), y: (anchor.y - height + nudge.value).rounded(), width: width, height: height)
    }

    private func place(_ n: Int) -> CGRect? {
        guard let l = lines.first(where: { $0.things?.contains(n) == true }) else { return nil }
        let f = frame, u = Paper.unit, k = n - l.things!.lowerBound
        return CGRect(x: f.minX + Double(Paper.side + k * (Paper.card.w + Paper.card.gap)) * u, y: f.minY + Double(Paper.top + l.y) * u - scroll * u, width: Double(Paper.card.w) * u, height: Double(Paper.card.h) * u)
    }
    private func slot(_ k: Int) -> CGRect? {
        guard let l = lines.last(where: { $0.card == k }) else { return nil }
        let f = frame, u = Paper.unit, s = slips[k].card.size
        return CGRect(x: f.minX + Double(Paper.side) * u, y: f.minY + (Double(Paper.top + l.y) - scroll.rounded()) * u, width: s.width, height: s.height)
    }
    /// The part of the paper that scrolls.
    private var window: CGRect { let f = frame; return CGRect(x: f.minX, y: f.minY + Double(Paper.top - 3) * Paper.unit, width: f.width, height: max(0, f.height - Double(2 * Paper.top - 6 + footHeight) * Paper.unit)) }

    func frame(ofThing n: Int) -> CGRect { let p = place(n)?.intersection(window) ?? .zero; return p.isNull ? .zero : p }
    func frame(ofButton id: String) -> CGRect {
        guard let b = buttons.first(where: { $0.button.id == id }) else { return .zero }
        let f = frame, u = Paper.unit, y = f.maxY - Double(Paper.top + footHeight) * u
        return CGRect(x: f.minX + Double(Paper.side + b.x) * u, y: y + Double(b.y) * u, width: Double(b.w) * u, height: 17 * u)
    }

    func hit(_ p: CGPoint) -> Hit? {
        guard isOpen, frame.contains(p) else { return nil }
        if let b = buttons.first(where: { frame(ofButton: $0.button.id).insetBy(dx: -4, dy: -6).contains(p) }) { return .button(b.button.id) }
        guard window.contains(p) else { return .paper }
        if let n = things.indices.first(where: { place($0)?.contains(p) ?? false }) { return .thing(n) }
        for k in slips.indices { if let r = slot(k), let h = slips[k].card.part(at: ((p.x - r.minX) / Paper.unit, (p.y - r.minY) / Paper.unit)) { return .card(k, h) } }
        let y = Int((p.y - frame.minY) / Paper.unit) - Paper.top + Int(scroll), x = Int((p.x - frame.minX) / Paper.unit) - Paper.side
        if let l = lines.first(where: { y >= $0.y - 1 && y < $0.y + $0.height + 1 && ($0.note != nil || $0.row != nil || !$0.caps.isEmpty) }) {
            if let id = l.note { return .note(id) }
            if let id = l.row { return .row(id) }
            if let c = l.caps.first(where: { x >= $0.x - 3 && x < $0.x + $0.w + 3 }) { return .cap(c.n) }
        }
        return .paper
    }

    /// The lines you can click, for someone who listens. And the keys.
    var rows: [(id: Int, name: String, frame: CGRect)] {
        blocks.compactMap { if case .row(let id, let title, let note, let mark, let tag, _) = $0 { (id, title + (note.isEmpty ? "" : ", " + note) + (mark == .done ? ", done" : tag.isEmpty ? "" : ". " + tag), frame(ofRow: id)) } else { nil } }
    }
    /// The steps you can cross out.
    var steps: [(id: Int, name: String, frame: CGRect)] {
        let f = frame, u = Paper.unit
        return blocks.compactMap { b in
            guard case .step(let id, _, let text) = b, let l = lines.first(where: { $0.note == id }) else { return nil }
            let r = CGRect(x: f.maxX - 26 * u, y: f.minY + (Double(Paper.top + l.y) - scroll) * u, width: 22 * u, height: 12 * u).intersection(window)
            return (id, text, r.isNull ? .zero : r)
        }
    }
    var caps: [(name: String, isChosen: Bool, frame: CGRect)] {
        let f = frame, u = Paper.unit
        return lines.flatMap { l in l.caps.map { c in
            let r = CGRect(x: f.minX + Double(Paper.side + c.x) * u, y: f.minY + (Double(Paper.top + l.y) - scroll) * u, width: Double(c.w) * u, height: Double(l.keys == .caps ? 25 : l.height) * u).intersection(window)
            return (c.name, c.isChosen, r.isNull ? .zero : r)
        } }
    }
    func frame(ofRow id: Int) -> CGRect {
        let mine = lines.filter { $0.row == id }, f = frame, u = Paper.unit
        guard let a = mine.first, let b = mine.last else { return .zero }
        let r = CGRect(x: f.minX, y: f.minY + (Double(Paper.top + a.y - 2) - scroll) * u, width: f.width, height: Double(b.y + b.height - a.y + 3) * u).intersection(window)
        return r.isNull ? .zero : r
    }

    /// Whether you point at the cross that erases a note.
    func isOnCross(_ p: CGPoint) -> Bool { p.x > frame.maxX - 26 * Paper.unit }

    func scroll(by d: Double) {
        let old = scroll
        scroll = clamp(scroll - d / Paper.unit, 0, max(farthest, 0))
        if scroll != old { isStale = true }
    }

    func knock(_ force: Double) { nudge.speed += calm ? 0 : force }

    // MARK: Time

    /// True if something changed.
    func step(_ dt: Double, pointer: CGPoint?) -> Bool {
        guard isBusy else { return false }
        now += dt
        let over = pointer.flatMap(hit)
        if over != hovered { hovered = over; isStale = true }
        if isOpen, shown < Double(total) {
            // Quick when there's a lot to say, but it never just appears.
            let old = Int(shown), rest = Double(total) - shown
            shown = calm ? Double(total) : min(Double(total), shown + dt * max(58, rest * 1.6))
            if Int(shown) > old { isStale = true; if let c = letter(Int(shown) - 1), c != " " { onLetter(c) } }
        }
        let goal = wanted
        w.goal = goal.w; h.goal = goal.h
        (w.response, h.response) = isOpen ? (0.34, 0.34) : (0.18, 0.18); (w.damping, h.damping) = isOpen ? (0.76, 0.76) : (1, 1)
        if calm { w.jump(to: goal.w); h.jump(to: goal.h) }
        w.step(dt); h.step(dt); nudge.step(dt)
        var isMoving = !w.isSettled || !h.isSettled || !nudge.isSettled
        for n in things.indices where now >= things[n].start && (isTold || calm) {
            things[n].out.goal = 1; things[n].lift.goal = hovered == .thing(n) ? 1 : 0
            things[n].out.step(dt); things[n].lift.step(dt)
            if case .picture = things[n].art, things[n].out.value > 0.5, things[n].sharp < 1 { things[n].sharp = calm ? 1 : min(1, things[n].sharp + dt / 0.5); isMoving = true }
            if !things[n].out.isSettled || !things[n].lift.isSettled { isMoving = true }
        }
        let clip = window
        for k in slips.indices {
            guard let r = slot(k), slips[k].out.value < 0.99 || r.intersects(clip) else { continue }
            slips[k].out.step(dt); slips[k].dip.step(dt)
            if !slips[k].out.isSettled || !slips[k].dip.isSettled { isMoving = true }
            var on: Card.Hit?
            if case .card(k, let h) = hovered { on = h }
            let old = slips[k].card.high
            if slips[k].card.step(dt, over: on) { isStale = true }
            // It has more on it than a moment ago, or less.
            if slips[k].card.high != old { lay() }
            if photos(slips[k].card, dt) { isStale = true }
        }
        let dotted = busy == nil ? 0 : Int((now - busySince) / 0.13)
        if dotted != wasDotted { wasDotted = dotted; isStale = true }
        defer { isStale = false }
        if isStale || isMoving { draw() }
        return isStale || isMoving
    }

    private func letter(_ n: Int) -> Character? {
        var n = n
        for l in lines.dropFirst(min(live, lines.count)) where l.things == nil && l.card == nil {
            for r in l.runs where !(l.runs.count > 1 && r.x < 9 && r.text.last == ".") { if n < r.text.count { return r.text[r.text.index(r.text.startIndex, offsetBy: n)] }; n -= r.text.count }
        }
        return nil
    }

    // MARK: Pictures

    private func load(_ n: Int) {
        let t = things[n]
        if let i = t.photo {
            Task { [photo] in
                guard let image = await photo(i), things.indices.contains(n), things[n].photo == i else { return }
                put(image, on: n, isIcon: false)
            }
            return
        }
        guard let path = t.path else { things[n].art = .link; return }
        var isFolder: ObjCBool = false
        FileManager.default.fileExists(atPath: path, isDirectory: &isFolder)
        if isFolder.boolValue, (path as NSString).pathExtension.isEmpty { things[n].art = .folder; return }
        let request = QLThumbnailGenerator.Request(fileAt: URL(filePath: path), size: CGSize(width: 140, height: 100), scale: 2, representationTypes: [.thumbnail, .icon])
        Task {
            guard let r = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request), things.indices.contains(n), things[n].path == path else { return }
            put(r.cgImage, on: n, isIcon: r.type == .icon)
        }
    }

    private func put(_ image: CGImage, on n: Int, isIcon: Bool) {
        let w = max(1, image.width), h = max(1, image.height)
        guard let texture = renderer.texture(Decode.pixels(image, width: w, height: h), width: w, height: h) else { return }
        things[n].art = .picture(texture, aspect: Double(w) / Double(h), isIcon: isIcon)
        isStale = true
    }

    // MARK: Drawing

    private func draw() {
        let height = Int(h.value.rounded(.up)), full = (wide + 2, max(16, (Int(anchor.y / Paper.unit) + 15) / 16 * 16))
        if canvas.width != full.0 || canvas.height != full.1 { canvas = Canvas(width: full.0, height: full.1) } else { canvas.clear() }
        guard height > 14 else { return }
        let left = Paper.side, foot0 = height - Paper.top - footHeight, view = Paper.top - 2..<max(Paper.top - 2, min(foot0, height - 6)), width = Int(w.value), columns = 0..<max(0, width - 3)
        var letters = 0
        let more = content - Int(scroll) > room, less = scroll > 0.5
        for (n, l) in lines.enumerated() {
            let y = Paper.top + l.y - Int(scroll)
            defer { if n >= live, l.things == nil { letters += l.letters } }
            guard y < view.upperBound, y + l.height > view.lowerBound, l.card == nil else { continue }
            if let r = l.things { for (k, t) in r.enumerated() { name(things[t], t, left + k * (Paper.card.w + Paper.card.gap), y, view) }; continue }
            // Only whole lines, like on an old terminal.
            guard y >= view.lowerBound - 1, y + 9 <= view.upperBound else { continue }
            if l.keys != .caps { if l.keys == .steps { steps(l, left, y, view) } else { choice(l, left, y, view) }; continue }
            if let icon = l.icon { picture(icon, left, y, width - Paper.side, view) }
            if !l.caps.isEmpty { for c in l.caps { cap(c.name, left + c.x, y, c.w, isChosen: c.isChosen, isOver: hovered == .cap(c.n), view) }; continue }
            var budget = n >= live ? Int(shown) - letters : .max
            guard budget > 0 else { continue }
            if l.isRuled { for x in stride(from: left, to: width - Paper.side, by: 2) where view.contains(y + 10) { canvas.set(x, y + 10, Paper.shade) } }
            if l.isCode { for v in y - 1..<y + l.height - 1 where view.contains(v) { for u in left..<max(left, width - Paper.side) { canvas.set(u, v, Paper.shade) } } }
            let isChosen = l.note != nil && hovered == l.note.map { .note($0) }, isOnRow = l.row != nil && hovered == l.row.map { .row($0) }
            if isOnRow { for v in y - (l.isFirst ? 2 : 0)..<y + l.height + (lines.indices.contains(n + 1) && lines[n + 1].row == l.row ? 0 : -1) where view.contains(v) { for u in 6..<width - 6 { canvas.set(u, v, Paper.shade) } } }
            if let m = l.mark { mark(m, left, y, isOnRow, view) }
            if !l.tag.isEmpty, l.mark == .todo || isOnRow {
                let end = width - Paper.side - (l.erases ? 14 : 0), start = end - font.width(l.tag) - 10
                if l.mark == .todo { for v in -2..<11 where view.contains(y + v) { for u in start..<end where !((v == -2 || v == 10) && (u == start || u == end - 1)) { canvas.set(u, y + v, isOnRow ? 0x7BE05E : 0x58C93B) } } }
                font.write(l.tag, start + 5, y + 1, l.mark == .todo ? Style.ink : Paper.red, on: &canvas, rows: view, columns: columns)
            }
            if l.isBullet { let x = left + (l.runs.first?.x ?? 9) - 7; for v in 3..<6 { for u in 0..<3 where view.contains(y + v) { canvas.set(x + u, y + v, Style.tongue) } } }
            for r in l.runs where budget > 0 {
                let s = r.text.count <= budget ? r.text : String(r.text.prefix(budget))
                font.write(s, left + r.x, y + 1, isChosen ? Paper.red : r.color, on: &canvas, rows: view, columns: columns)
                budget -= r.text.count
            }
            // The cross, on the line you point at.
            if isChosen || isOnRow && l.erases, l.isFirst, view.contains(y + 4) { for k in 0..<5 { for d in 0..<2 { canvas.set(width - Paper.side - 7 + k + d, y + 2 + k, Style.tongue); canvas.set(width - Paper.side - 3 - k + d, y + 2 + k, Style.tongue) } } }
        }
        if let busy {
            let y = min(view.upperBound - 11, Paper.top + content - 11 - Int(scroll)), k = Int((now - busySince) / 0.13)
            for d in 0..<3 { let up = calm ? 0 : [0, 1, 2, 1, 0, 0, 0, 0][(k + 8 - d * 2) % 8]; for v in 0..<3 { for u in 0..<3 { canvas.set(left + d * 6 + u, y + 4 - up + v, d == 0 || !calm ? Style.tongue : Paper.faded) } } }
            if !busy.isEmpty { font.write(String(fit(busy).prefix(k * 3)), left + 24, y + 1, Paper.faded, on: &canvas, rows: view, columns: columns) }
        }
        // There's more above or below.
        func arrow(_ y: Int, _ way: Int) { for k in 0..<3 { for x in -2 + k..<3 - k { canvas.set(width - 9 + x, y + (way > 0 ? k : 2 - k), Style.tongue) } } }
        if less { arrow(5, -1) }
        if more, isTold { arrow(view.upperBound + (foot == nil ? 1 : -4), 1) }

        guard foot != nil, foot0 > 0 else { return }
        let rows = 0..<height - 2
        for x in stride(from: left, to: width - Paper.side, by: 4) { canvas.set(x, foot0 + 1, 0xB9AC88); canvas.set(x + 1, foot0 + 1, 0xB9AC88) }
        for l in footLines { for r in l.runs { font.write(r.text, left + r.x, foot0 + l.y + 1, r.color, on: &canvas, rows: rows, columns: columns) } }
        // While it unfolds, a button waits until it fits.
        for b in buttons where left + b.x + b.w <= width - 6 {
            let isOver = hovered == .button(b.button.id), color: UInt32 = b.button.isMain ? (isOver ? 0x7BE05E : 0x58C93B) : isOver ? 0xD8C9A6 : Paper.shade
            canvas.block(left + b.x..<left + b.x + b.w, foot0 + b.y..<foot0 + b.y + 17, color)
            font.write(b.button.title, left + b.x + 9, foot0 + b.y + 5, Style.ink, on: &canvas, rows: rows)
        }
    }

    /// In front of a line you can click: a triangle, a tick in a green box, or an empty box.
    private func mark(_ m: Mark, _ x: Int, _ y: Int, _ isOver: Bool, _ view: Range<Int>) {
        func dots(_ rows: [String], _ color: UInt32, _ dx: Int = 0, _ dy: Int = 0) { for (r, row) in rows.enumerated() where view.contains(y + dy + r) { for (c, dot) in row.enumerated() where dot == "#" { canvas.set(x + dx + c, y + dy + r, color) } } }
        let full = [".#########."] + Array(repeating: "###########", count: 9) + [".#########."], empty = [".#########."] + Array(repeating: "#.........#", count: 9) + [".#########."]
        switch m {
        case .play: dots(["##.....", "####...", "######.", "#######", "######.", "####...", "##....."], isOver ? Style.tongue : 0x58C93B, 2, 1)
        case .done: dots(full, 0x58C93B, 0, -1); dots(["......#", ".....##", "#...##.", "##.##..", ".###...", "..#...."], Style.ink, 2, 2)
        case .todo: dots(empty, isOver ? Style.ink : 0xB9AC88, 0, -1)
        }
    }

    /// A key, the way it looks on a keyboard. The chosen one is green.
    private func cap(_ name: String, _ x: Int, _ y: Int, _ w: Int, isChosen: Bool, isOver: Bool, _ view: Range<Int>) {
        let down = isChosen && isCapDown ? 3 : 0, face: UInt32 = isChosen ? 0x58C93B : isOver ? 0xFFFDF4 : 0xF3E8CB, side: UInt32 = isChosen ? 0x2C8F3F : 0xC2B48F
        func box(_ top: Int, _ high: Int, _ c: UInt32) { for v in 0..<high where view.contains(y + top + v) { for u in 0..<w where min(u, w - 1 - u) + min(v, high - 1 - v) >= 2 { canvas.set(x + u, y + top + v, c) } } }
        box(down, 25 - down, side)
        box(down, 21, face)
        font.write(name, x + 8, y + down + 7, Style.ink, on: &canvas, rows: view)
    }

    /// All choices in one tray. The chosen one is a green key that sticks out.
    private func choice(_ l: Line, _ x: Int, _ y: Int, _ view: Range<Int>) {
        func box(_ xs: Range<Int>, _ top: Int, _ high: Int, _ c: UInt32) { for v in 0..<high where view.contains(y + top + v) { for u in xs where min(u - xs.lowerBound, xs.upperBound - 1 - u) + min(v, high - 1 - v) >= 2 { canvas.set(x + u, y + top + v, c) } } }
        box(0..<(l.caps.last.map { $0.x + $0.w } ?? 0), 1, 22, Paper.shade)
        for c in l.caps {
            let r = c.x + 2..<c.x + c.w - 2, isOver = hovered == .cap(c.n)
            if c.isChosen { box(r, 1, 21, 0x2C8F3F); box(r, 0, 19, isOver ? 0x7BE05E : 0x58C93B) } else if isOver { box(r, 3, 18, 0xFFFDF4) }
            font.write(c.name, x + c.x + (c.w - font.width(c.name)) / 2, y + (c.isChosen ? 6 : 8), c.isChosen || isOver ? Style.ink : Paper.faded, on: &canvas, rows: view)
        }
    }

    /// Steps that go up. Everything up to the chosen one is green, and it shows how far it would go where you point.
    private func steps(_ l: Line, _ x: Int, _ y: Int, _ view: Range<Int>) {
        let chosen = l.caps.firstIndex { $0.isChosen } ?? 0, over = l.caps.firstIndex { hovered == .cap($0.n) }
        for (k, c) in l.caps.enumerated() {
            let high = 5 + k * 3, isOn = k <= chosen, isNext = over.map { k <= $0 && !isOn } ?? false
            for v in 18 - high..<18 where view.contains(y + v) { for u in 2..<c.w - 2 where min(u - 2, c.w - 3 - u) + min(v - 18 + high, 17 - v) >= 1 {
                canvas.set(x + c.x + u, y + v, isOn ? (v >= 16 ? 0x2C8F3F : 0x58C93B) : isNext ? 0xB9DE9A : v >= 16 ? 0xD8C9A6 : Paper.shade)
            } }
            font.write(c.name, x + c.x + (c.w - font.width(c.name)) / 2, y + 21, c.isChosen || over == k ? Style.ink : Paper.faded, on: &canvas, rows: view)
        }
    }

    /// A little picture in front of a heading, and the dotted line above it.
    private func picture(_ name: String, _ x: Int, _ y: Int, _ end: Int, _ view: Range<Int>) {
        for u in stride(from: x, to: end, by: 4) where view.contains(y - 8) { canvas.set(u, y - 8, 0xB9AC88); canvas.set(u + 1, y - 8, 0xB9AC88) }
        guard let rows = Icons.find(name)?.first else { return }
        for (r, row) in rows.enumerated() where view.contains(y - 2 + r) { for (c, dot) in row.enumerated() { if let color = Icons.paint[dot] { canvas.set(x + c, y - 2 + r, color) } } }
    }

    /// The name below a card, and what's on it if it isn't a picture.
    private func name(_ t: Thing, _ n: Int, _ x: Int, _ y: Int, _ view: Range<Int>) {
        guard t.out.value > 0.92 else { return }
        let isOver = hovered == .thing(n), y = y - Int((t.lift.value * 2).rounded())
        // Two lines, broken where there's room.
        var rows = [""], rest = Substring(t.name)
        while let c = rest.first {
            if font.width(rows[rows.count - 1] + String(c)) > Paper.card.w - 2 {
                if rows.count == 2 { rows[1] = String(rows[1].dropLast(2)) + ".."; break }
                // It breaks after a dash or a space, if there's one.
                let cut = rows[0].lastIndex { "-_ .".contains($0) }.map { rows[0].index(after: $0) }, long = cut.map { rows[0].distance(from: rows[0].startIndex, to: $0) } ?? 0
                if let cut, long * 3 > rows[0].count { rows.append(String(rows[0][cut...])); rows[0] = String(rows[0][..<cut]) } else { rows.append("") }
            }
            rows[rows.count - 1].append(c); rest.removeFirst()
        }
        for (k, r) in rows.enumerated() { font.write(r, x + 1, y + Paper.card.picture + 5 + k * 10, isOver ? Paper.red : Style.ink, on: &canvas, rows: view) }
        if rows.count == 1, !t.note.isEmpty { font.write(font.width(t.note) > Paper.card.w ? String(t.note.prefix(12)) + ".." : t.note, x + 1, y + Paper.card.picture + 15, Paper.faded, on: &canvas, rows: view) }
        let mx = x + Paper.card.w / 2, my = y + Paper.card.picture / 2
        func dots(_ rows: [String], _ colors: [Character: UInt32], _ k: Int = 2) {
            let w = rows[0].count * k, h = rows.count * k
            for (r, row) in rows.enumerated() { for (c, dot) in row.enumerated() { if let color = colors[dot] { for a in 0..<k { for b in 0..<k where view.contains(my - h / 2 + r * k + a) { canvas.set(mx - w / 2 + c * k + b, my - h / 2 + r * k + a, color) } } } } }
        }
        switch t.art {
        case .folder: dots(["ooooo.......", "oyyyyoooooo.", "oyyyyyyyyyyo", "oYYYYYYYYYYo", "oYYYYYYYYYYo", "oYYYYYYYYYYo", "oYYYYYYYYYYo", "oooooooooooo"], ["o": 0xB85A12, "y": 0xFFE38A, "Y": 0xFFC23C], 3)
        case .link: dots(["...bbbbb...", ".bbsgsssbb.", ".bsgggsssb.", "bssggggsssb", "bsssggssggb", "bssssgsgggb", "bsssssssggb", ".bsssgsssb.", ".bbsggssbb.", "...bbbbb..."], ["b": 0x2F4FA8, "s": 0x8FD9F2, "g": 0x58C93B], 3)
        case .waiting, .picture: break
        }
    }

    func draw(_ pen: Renderer.Pen, _ pictures: Pictures) {
        guard isBusy, h.value > 3 else { return }
        let f = frame, color = Color.packed(Style.paper)
        pen.quads(pictures) { out in
            var n = 0
            func quad(_ r: CGRect, _ corner: Double = 0, _ c: UInt32? = nil) { out[n] = Quad(x: Float(r.midX), y: Float(r.midY), width: Float(r.width), height: Float(r.height), color: c ?? color); out[n].corner = Float(corner); n += 1 }
            // The tip points at the frog.
            let tip = h.value > 16 ? [28.0, 18, 8].enumerated().map { k, w in CGRect(x: (clamp(anchor.x, f.minX + 24, f.maxX - 24) - w / 2).rounded(), y: f.maxY + Double(k) * 6, width: w, height: 6) } : []
            if hasEdge {
                quad(f.insetBy(dx: -2, dy: -2), min(6, f.height / 6), Color.packed(Style.ink))
                for r in tip { quad(CGRect(x: r.minX - 2, y: r.minY, width: r.width + 4, height: 8), 0, Color.packed(Style.ink)) }
            }
            quad(f, min(6, f.height / 6))
            for r in tip { quad(r) }
            if [.book, .saw].contains(kind) { quad(CGRect(x: f.minX + Double(Paper.side - 5) * 2, y: f.minY + 8, width: 2, height: max(0, f.height - 16)), 0, Color.packed(0xFF8FA3)) }
            return n
        }
        // Cards on their way out of the frog, and the ones that lie on the paper.
        let clip = window
        for n in things.indices where things[n].out.value > 0.01 {
            guard let place = place(n) else { continue }
            let t = things[n], k = t.out.value, isLanded = k > 0.92, s = clamp(k, 0.05, 1.08)
            let home = CGRect(x: place.minX, y: place.minY - (t.lift.value * 4).rounded(), width: place.width, height: Double(Paper.card.picture) * Paper.unit)
            let r = CGRect(x: mix(t.from.x, home.midX, k) - home.width * s / 2, y: mix(t.from.y, home.midY, k) - 90 * 4 * clamp(k) * (1 - clamp(k)) - home.height * s / 2, width: home.width * s, height: home.height * s)
            let seen = isLanded ? r.intersection(clip) : r
            guard !seen.isNull, seen.width > 2, seen.height > 2 else { continue }
            pen.quads(pictures) { out in
                out[0] = Quad(x: Float(seen.midX), y: Float(seen.midY), width: Float(seen.width), height: Float(seen.height), color: Color.packed(0xD8C9A6)); out[0].corner = seen.height == r.height ? 4 : 0
                let inner = seen.insetBy(dx: 2, dy: 2)
                out[1] = Quad(x: Float(inner.midX), y: Float(inner.midY), width: Float(max(1, inner.width)), height: Float(max(1, inner.height)), color: Color.packed(0xFFFDF4)); out[1].corner = seen.height == r.height ? 4 : 0
                return 2
            }
            guard case .picture(let texture, let aspect, let isIcon) = t.art else { continue }
            // An icon stands on its own, a page or a photo fills the card.
            let area = r.insetBy(dx: isIcon ? 10 : 4, dy: isIcon ? 8 : 4), shape = area.width / area.height
            let size = isIcon ? CGSize(width: min(area.width, area.height * aspect), height: min(area.height, area.width / aspect)) : area.size
            let box = CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height), part = isLanded ? box.intersection(clip) : box
            guard !part.isNull, part.width > 2, part.height > 2 else { continue }
            var crop = isIcon ? SIMD4<Float>(0, 0, 1, 1) : Photo.middle(Float(aspect), shape: Float(shape))
            // A page shows its top.
            if !isIcon, aspect < shape { crop.y = 0 }
            crop.y += crop.w * Float((part.minY - box.minY) / box.height); crop.w *= Float(part.height / box.height)
            var p = Photo(center: SIMD2(Float(part.midX), Float(part.midY)), size: SIMD2(Float(part.width), Float(part.height)))
            p.crop = crop
            p.blocks = t.sharp >= 1 ? 0 : Float(exp2(2 + (t.sharp * 5).rounded(.down)))
            pen.photo(p, texture)
        }
        pen.canvas(canvas, id: 40, at: CGPoint(x: f.minX, y: f.minY), pixel: Paper.unit)
        // The cards it made itself fly out the same way, and lie on top.
        for k in slips.indices {
            guard let r = slot(k), slips[k].out.value > 0.02, slips[k].card !== gone else { continue }
            let s = slips[k], o = s.out.value, id = 170 + k % 24
            if o > 0.985, s.out.isSettled || abs(o - 1) < 0.004 { s.card.draw(pen, id: id, at: CGPoint(x: r.minX, y: (r.minY + s.dip.value).rounded()), pixel: Paper.unit, clip: clip.insetBy(dx: 0, dy: -4)); continue }
            let g = clamp(o, 0.05, 1.08), mid = CGPoint(x: mix(s.from.x, r.midX, o), y: mix(s.from.y, r.midY, o) - 60 * 4 * clamp(o) * (1 - clamp(o)))
            s.card.draw(pen, id: id, at: CGPoint(x: mid.x - r.width * g / 2, y: mid.y - r.height * g / 2), pixel: Paper.unit * g)
        }
    }
}
