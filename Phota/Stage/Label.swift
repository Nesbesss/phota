import CoreGraphics
import Foundation

/// The block the frog sits on. It is the only place with words in the whole app.
final class Label {
    enum Text: Equatable {
        /// Words, and maybe something in smaller print next to them.
        case words(String, note: String = "")
        /// A number that rolls like the counter on an old tape deck.
        case count(Int, String)
        /// What you're typing, and how many photos match, once that's known.
        case typed(String, Int?)
        /// What you're typing, and what the frog has to say about it.
        case asked(String, String)
        /// What it hears you say, and how loud you were just now, from old to new.
        case hearing(String, [Int])
        /// What it's doing with your mouse, and a button to stop that.
        case sign(String)
        /// What it just saw you do, and a button for when you're done.
        case show(String)
    }

    /// A dark edge around it, for when it lies on top of something else.
    var hasEdge = false

    var text = Text.words("") { didSet { if text != oldValue { changed(from: oldValue) } } }
    private(set) var canvas = Canvas(width: 640, height: Label.height + 4, originX: 320, originY: 1)
    static let height = 16

    /// The middle of its top edge, and the size of one of its pixels.
    private var across = Spring(0, response: 0.42, damping: 0.8), y = Spring(0, response: 0.42, damping: 0.8), unit = Spring(3, response: 0.42, damping: 1)
    /// It gives a little when the frog lands on it.
    private var dip = Spring(0, response: 0.22, damping: 0.42)
    private var width = Spring(0, response: 0.24, damping: 0.8)
    private var rolled = 0.0
    private var clock = 0.0, typedAt = 0.0
    private(set) var isMoving = true
    var shake = 0.0

    /// How wide the screen is. Long words push it away from the edge.
    var room = 0.0
    var isPlaced = false
    private var x: Double { let half = width.value / 2 * size + 8; return room > 2 * half ? clamp(across.value, half, room - half) : across.value }
    var top: CGPoint { CGPoint(x: x, y: y.value + dip.value) }
    /// Where it's going, or already is.
    var goal: CGPoint { CGPoint(x: across.goal, y: y.goal) }
    /// Where the frog's feet go.
    var middle: CGPoint { CGPoint(x: across.value, y: y.value + dip.value) }
    var size: Double { unit.value }
    var frame: CGRect { CGRect(x: x - width.value / 2 * size, y: top.y, width: width.value * size, height: Double(Label.height) * size) }

    func place(_ point: CGPoint, size: Double, animated: Bool, quickly: Bool = false) {
        across.response = quickly ? 0.09 : 0.42; y.response = quickly ? 0.09 : 0.42
        across.goal = point.x; y.goal = point.y; unit.goal = size
        if !animated || !isPlaced { across.jump(to: point.x) }
        if !animated { y.jump(to: point.y); unit.jump(to: size) }
        isPlaced = true
        isMoving = true
    }

    /// The stop button on the sign.
    var stopFrame: CGRect? {
        guard case .sign = text, let stop else { return nil }
        return CGRect(x: x + Double(stop.lowerBound) * size, y: top.y + 2 * size, width: Double(stop.count) * size, height: 12 * size)
    }
    private var stop: Range<Int>?
    var isHot = false

    func knock(_ force: Double) { dip.speed += force; isMoving = true }

    private func changed(from old: Text) {
        isMoving = true
        if case .words = text { if case .words = old {} else { typedAt = clock }; if old == .words("") { typedAt = clock } }
        if case .count(let n, _) = text, n == 0 { rolled = 0 }
    }

    func step(_ dt: Double) {
        clock += dt
        width.goal = Double(content)
        // It grows at once and shrinks slowly, so it doesn't flicker while you move over the photos.
        width.response = width.goal > width.value ? 0.2 : 0.45
        across.step(dt); y.step(dt); unit.step(dt); dip.step(dt); width.step(dt)
        var rolling = false
        if case .count(let n, _) = text {
            rolled += (Double(n) - rolled) * (1 - exp(-dt * 7))
            if abs(Double(n) - rolled) < 0.02 { rolled = Double(n) } else { rolling = true }
        }
        isMoving = rolling || shake != 0 || clock - typedAt < 1 || !(across.isSettled && y.isSettled && unit.isSettled && width.isSettled && dip.isSettled)
        draw()
    }

    var spoken: String {
        switch text {
        case .words(let a, let b): b.isEmpty ? a : a + ", " + b
        case .count(let n, let what): "\(n) \(what.isEmpty ? "photos found" : what)"
        case .typed(let a, let n): a + (n.map { ", \($0) photos" } ?? "")
        case .asked(let a, let b): a + ", " + b
        case .hearing(let a, _): a
        case .sign(let a): a + ". Escape stops me"
        case .show(let a): a + ". Click when you're done"
        }
    }

    // MARK: Drawing

    private static let side = 7
    private let font = PixelFont.shared

    private var content: Int {
        switch text {
        case .words(let a, let b): a.isEmpty ? 0 : font.width(a) + (b.isEmpty ? 0 : 9 + font.width(b)) + 2 * Label.side
        case .count(let n, let what): number(n).reduce(0) { $0 + cell($1) } + (what.isEmpty ? -1 : 4 + font.width(what)) + 2 * Label.side
        case .typed(let a, let n): font.width(a) + 3 + (n.map { 10 + font.width(number($0)) } ?? 0) + 2 * Label.side
        case .asked(let a, let b): font.width(a) + 3 + (b.isEmpty ? 0 : 10 + font.width(b)) + 2 * Label.side
        case .hearing(let a, let bars): bars.count * 3 + 5 + font.width(a) + 2 * Label.side
        case .sign(let a): font.width(a) + 10 + font.width("esc") + 5 + font.width("stop") + 10 + Label.side + 3
        case .show(let a): font.width(a) + 9 + font.width("done") + 10 + Label.side + 3
        }
    }

    private func number(_ n: Int) -> String { n.formatted(.number.locale(Locale(identifier: "en"))) }
    /// All digits take the same room, so the number doesn't jitter while it rolls.
    private func cell(_ c: Character) -> Int { c.isNumber ? 6 : font[c].width }

    private func draw() {
        canvas.clear()
        let w = Int(width.value.rounded())
        guard w > 4 else { return }
        let left = -(w / 2) + Int(shake.rounded())
        canvas.block(left..<(left + w), 0..<Label.height, Style.paper)
        let ink = Style.ink, faded: UInt32 = 0x7A7058
        var x = left + (w - Int(width.goal.rounded())) / 2 + Label.side
        let y = 4
        func type(_ words: String, _ note: String) {
            x = font.write(words, x, y, ink, on: &canvas)
            if Int(clock / 0.5) % 2 == 0 { for dy in -1..<8 { canvas.set(x, y + dy, Style.tongue); canvas.set(x + 1, y + dy, Style.tongue) } }
            font.write(note, x + 12, y, faded, on: &canvas)
        }
        switch text {
        case .words(let words, let note):
            let shown = String(words.prefix(Int((clock - typedAt) / 0.018)))
            x = font.write(shown, x, y, ink, on: &canvas)
            if !note.isEmpty, shown.count == words.count { font.write(note, x + 8, y, faded, on: &canvas) }
        case .count(let n, let what):
            let digits = Array(number(max(n, Int(rolled)))), places = digits.filter(\.isNumber).count
            var place = places
            for c in digits {
                guard c.isNumber else {
                    if rolled >= pow(10, Double(place)) { font.write(String(c), x, y, ink, on: &canvas) }
                    x += font[c].width
                    continue
                }
                place -= 1
                roll(place, x, y)
                x += 6
            }
            if !what.isEmpty { font.write(what, x + 4, y, ink, on: &canvas) }
        case .typed(let words, let n): type(words, n.map(number) ?? "")
        case .asked(let words, let note): type(words, note)
        case .hearing(let words, let bars):
            for (n, b) in bars.enumerated() { for v in 0..<max(2, min(10, b)) { for u in 0..<2 { canvas.set(x + n * 3 + u, y + 3 + b / 2 - v, Style.tongue) } } }
            font.write(words, x + bars.count * 3 + 5, y, ink, on: &canvas)
        case .sign(let words):
            // The button keeps to the right, also while the sign grows.
            let end = left + w - 3, start = end - font.width("stop") - 10
            canvas.block(start..<end, 3..<(Label.height - 3), isHot ? Style.ink : Style.tongue)
            font.write("stop", start + 5, y, Style.paper, on: &canvas)
            font.write("esc", start - 5 - font.width("esc"), y, faded, on: &canvas)
            // While it's still narrow there's no room for words yet, and a range that ends before it starts is a crash.
            font.write(words, left + Label.side, y, ink, on: &canvas, columns: (left + 3)..<max(left + 3, start - 9 - font.width("esc")))
            stop = start..<end
        case .show(let words):
            let end = left + w - 3, start = end - font.width("done") - 10
            canvas.block(start..<end, 3..<(Label.height - 3), isHot ? Style.ink : 0x2C8F3F)
            font.write("done", start + 5, y, Style.paper, on: &canvas)
            font.write(words, left + Label.side, y, ink, on: &canvas, columns: (left + 3)..<max(left + 3, start - 4))
        }
        if hasEdge { canvas.addEdge(Style.ink) }
    }

    /// One wheel of the counter. A wheel only turns while the one to its right goes from 9 to 0.
    private func roll(_ place: Int, _ x: Int, _ y: Int) {
        let unit = pow(10, Double(place)), rest = rolled.truncatingRemainder(dividingBy: unit)
        let digit = Int(rolled / unit) % 10, turn = place == 0 ? rolled - rolled.rounded(.down) : max(0, rest - unit + 1)
        let shift = Int((turn * 11).rounded())
        func put(_ d: Int, _ dy: Int) {
            let c = Character("\(d)")
            font.write(String(c), x + (6 - font[c].width) / 2, y + dy, Style.ink, on: &canvas, rows: 1..<(Label.height - 1))
        }
        if rolled < unit, place > 0, turn == 0 { return } // no zeros in front
        put(digit, -shift)
        if shift > 0 { put((digit + 1) % 10, 11 - shift) }
    }
}
