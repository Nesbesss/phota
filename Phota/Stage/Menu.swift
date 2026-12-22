import CoreGraphics
import Foundation
import simd

/// The main menu: cards with photos worth seeing again. They start in a row, and you can put them anywhere. The frog hops
/// onto the one you point at.
final class Menu {
    struct Card {
        var kind: Highlight.Kind, name: String
        /// The photos it shows one after the other, and everything behind it.
        var cover: [Int], all: [Int]
        /// What the desk calls it, so it's in the same place next time.
        fileprivate(set) var id = ""
        fileprivate var x = Spring(0, response: 0.5, damping: 0.74), y = Spring(0, response: 0.5, damping: 0.74), side = Spring(0, response: 0.42, damping: 0.78)
        /// It gives a little when the frog lands on it.
        fileprivate var dip = Spring(0, response: 0.24, damping: 0.4)
        /// When it comes out of the frog, and since when it shows which photo.
        fileprivate var start = 0.0, shown = 0, since = 0.0
        /// The card with everything is a little wall.
        fileprivate var tiles: [(item: Int, since: Double)] = []

        init(kind: Highlight.Kind, name: String, cover: [Int], all: [Int]) { self.kind = kind; self.name = name; self.cover = cover; self.all = all }
    }

    private static let gap = 22.0, largest = 250.0, across = 9
    /// How long a card shows one photo, and how long it takes to fall apart into big pixels.
    private static let rest = 5.2, fall = 0.3

    private(set) var cards: [Card] = []
    private(set) var selected: Int?
    private(set) var isOpen = false
    /// Cards are travelling. Photos that change on them don't count.
    private(set) var isMoving = false
    private var now = 0.0, screen = CGSize.zero, count = 0, flipped = 0.0
    private let desk: Desk
    /// How high the row is, as a part of the screen.
    var height = 0.44
    /// The order they lie in, the last on top. And the one in your hand.
    private var pile: [Int] = []
    private(set) var held: Int?

    init(desk: Desk) { self.desk = desk }

    /// Reduce Motion: cards are simply there.
    var calm = false

    var hasPicture: (Int) -> Bool = { _ in false }
    var look: (Int) -> (aspect: Float, average: UInt32) = { _ in (1, 0) }
    var isVideo: (Int) -> Bool = { _ in false }

    /// How many cards fit next to each other.
    static func room(_ screen: CGSize) -> Int { max(3, min(6, Int((screen.width - 2 * Style.margin + gap) / (200 + gap)))) }

    // MARK: Places

    private(set) var side = Menu.largest

    /// A small row at the top, to make room for cards you made.
    var isSmall = false { didSet { if isSmall != oldValue { measure() } } }

    private var full: Double {
        let n = Double(max(1, cards.count))
        return min(Menu.largest, (screen.width - 2 * Style.margin - 24 - (n - 1) * Menu.gap) / n, screen.height * (height < 0.4 ? 0.3 : 0.36)).rounded(.down)
    }
    private func measure() { side = isSmall ? min(full, max(96, min(150, screen.height * 0.16))).rounded(.down) : full }

    /// The middle of a card when nobody touches it. With its name, it's a bit higher than it's wide.
    private func place(_ n: Int) -> CGPoint {
        desk.place(cards[n].id, usual: CGPoint(x: (screen.width / 2 + (Double(n) - Double(cards.count - 1) / 2) * (side + Menu.gap)).rounded(), y: middle), size: CGSize(width: side, height: side))
    }
    /// The middle of the row, and where its names end.
    var middle: Double { isSmall ? 30 + (side / 2).rounded() : row }
    /// Where it usually is.
    var row: Double { min(screen.height * height, max(full / 2 + 20, floor - 62 - full / 2)).rounded() }
    /// Below this there's something else.
    var floor = Double.infinity
    var bottom: Double { row + full / 2 + 62 }

    func frame(_ n: Int) -> CGRect {
        let c = cards[n], s = c.side.value
        return CGRect(x: c.x.value - s / 2, y: c.y.value + c.dip.value - s / 2, width: s, height: s)
    }

    /// Where the frog sits on a card, now and when the card has come to rest.
    func seat(_ n: Int) -> CGPoint { let f = frame(n); return CGPoint(x: f.midX, y: f.minY + 4) }
    func restingSeat(_ n: Int) -> CGPoint { CGPoint(x: cards[n].x.goal, y: cards[n].y.goal - cards[n].side.goal / 2 + 4) }

    /// The name below a card belongs to it.
    func card(at p: CGPoint) -> Int? {
        guard isOpen else { return nil }
        return pile.last { n in let c = place(n); return abs(p.x - c.x) < (side + Menu.gap) / 2 && p.y > c.y - side / 2 - 12 && p.y < c.y + side / 2 + 62 }
    }

    // MARK: In your hand

    /// Every card but this one, where it lies.
    func others(_ n: Int?) -> [CGRect] { cards.indices.filter { $0 != n }.map { let c = place($0); return CGRect(x: c.x - side / 2, y: c.y - side / 2, width: side, height: side) } }

    func grab(_ n: Int) {
        held = n
        pile.removeAll { $0 == n }; pile.append(n)
        cards[n].x.response = 0.1; cards[n].y.response = 0.1; cards[n].side.response = 0.25; cards[n].side.damping = 0.6
        cards[n].side.goal = (side * 1.12).rounded()
        isMoving = true
    }

    func goal(_ n: Int) -> CGPoint { CGPoint(x: cards[n].x.goal, y: cards[n].y.goal) }
    func carry(to p: CGPoint) { if let n = held { cards[n].x.goal = p.x; cards[n].y.goal = p.y; isMoving = true } }

    /// Puts it down. If there's a card there already, that one takes its old place.
    func drop(at p: CGPoint) {
        guard let n = held else { return }
        let old = place(n)
        held = nil
        cards[n].since = max(cards[n].since, now - 1)
        if let k = cards.indices.first(where: { $0 != n && hypot(place($0).x - p.x, place($0).y - p.y) < side * 0.45 }) {
            let there = place(k)
            desk.put(cards[n].id, at: there); desk.put(cards[k].id, at: old)
        } else { desk.put(cards[n].id, at: p) }
        settle()
        cards[n].dip.speed += calm ? 0 : 60
    }

    /// Everything goes to its place, wherever that is now.
    func settle() {
        for k in cards.indices { cards[k].x.response = 0.45; cards[k].y.response = 0.45; cards[k].side.response = 0.3; aim(k); if calm { land(k) } }
        isMoving = true
    }

    func resize(_ size: CGSize) {
        screen = size
        measure()
        for n in cards.indices { aim(n); land(n) }
        isMoving = isOpen
    }

    private func aim(_ n: Int) {
        let p = place(n), isChosen = selected == n
        cards[n].x.goal = p.x
        cards[n].y.goal = p.y - (isChosen ? 6 : 0)
        cards[n].side.goal = isOpen ? (side * (isChosen ? 1.08 : selected == nil ? 1 : 0.95)).rounded() : 0
    }

    /// No travelling: it's there.
    private func land(_ n: Int) { cards[n].x.jump(to: cards[n].x.goal); cards[n].y.jump(to: cards[n].y.goal); cards[n].side.jump(to: cards[n].side.goal) }

    // MARK: What's on it

    /// The cards fly out of the frog's mouth, one after the other.
    func open(_ new: [Card], from mouth: CGPoint, after wait: Double = 0) {
        cards = new
        var seen: [Highlight.Kind: Int] = [:]
        for n in cards.indices { seen[cards[n].kind, default: 0] += 1; cards[n].id = "\(cards[n].kind) \(seen[cards[n].kind]!)" }
        pile = Array(cards.indices)
        measure()
        isOpen = true; isMoving = true
        selected = nil; held = nil
        for n in cards.indices {
            cards[n].start = now + (calm ? 0 : wait + 0.06 * Double(n))
            cards[n].since = cards[n].start + (calm ? 0 : 0.3)
            if !cards[n].all.isEmpty, cards[n].kind == .everything { cards[n].tiles = (0..<Menu.across * Menu.across).map { (cards[n].all[$0 * 7919 % cards[n].all.count], now - 1) } }
            aim(n)
            if calm { land(n); continue }
            let goal = cards[n]
            cards[n].x.jump(to: mouth.x); cards[n].y.jump(to: mouth.y); cards[n].side.jump(to: 0)
            (cards[n].x.goal, cards[n].y.goal, cards[n].side.goal) = (goal.x.goal, goal.y.goal, goal.side.goal)
            cards[n].y.speed = -screen.height * 1.1
        }
    }

    /// The scan has found more, or less.
    func recount(_ everything: [Int]) {
        guard let n = cards.firstIndex(where: { $0.kind == .everything }), !everything.isEmpty else { return }
        cards[n].all = everything
        for t in cards[n].tiles.indices { cards[n].tiles[t].item = everything[t * 7919 % everything.count] }
    }

    /// The one that was chosen waits until its photos are out.
    func close(from chosen: Int? = nil) {
        isOpen = false; isMoving = true
        selected = nil; held = nil
        for n in cards.indices { cards[n].side.goal = 0; cards[n].side.response = n == chosen ? 0.45 : 0.18; cards[n].side.damping = 1; if calm { cards[n].side.jump(to: 0) } }
    }

    func select(_ n: Int?) {
        guard isOpen, n != selected else { return }
        selected = n
        isMoving = true
        for k in cards.indices where k != held { cards[k].x.response = 0.3; cards[k].y.response = 0.3; cards[k].side.response = 0.3; aim(k); if calm { land(k) } }
    }

    /// The frog lands on it.
    func knock(_ n: Int) { cards[n].dip.speed += calm ? 0 : 130; isMoving = true }

    /// The photo a card shows now, or after `k` more.
    func cover(_ n: Int, after k: Int = 0) -> Int? { cards[n].cover.isEmpty ? nil : cards[n].cover[(cards[n].shown + k) % cards[n].cover.count] }

    /// What it needs to look good, the most urgent first.
    static func wanted(_ cards: [Card]) -> [Int] {
        cards.compactMap(\.cover.first) + cards.flatMap { c in c.kind == .everything ? (0..<across * across).map { c.all[$0 * 7919 % max(1, c.all.count)] } : Array(c.cover.dropFirst()) }
    }

    // MARK: Time

    var isBusy: Bool { isOpen || isMoving }

    /// True if something changed.
    func step(_ dt: Double) -> Bool {
        guard isBusy else { return false }
        now += dt
        var isTravelling = false, hasChanged = false
        for n in cards.indices {
            guard now >= cards[n].start else { isTravelling = true; continue }
            cards[n].x.step(dt); cards[n].y.step(dt); cards[n].side.step(dt); cards[n].dip.step(dt)
            if ![cards[n].x, cards[n].y, cards[n].side, cards[n].dip].allSatisfy({ abs($0.value - $0.goal) < 0.05 && abs($0.speed) < 0.5 }) { isTravelling = true }
            // On to the next photo. The card you're looking at is quicker.
            let age = now - cards[n].since
            if isOpen, cards[n].cover.count > 1, age > rest(n), let next = cover(n, after: 1), hasPicture(next) { cards[n].shown += 1; cards[n].since = now }
            if age < 0.8 || age > rest(n) - Menu.fall - 0.05 { hasChanged = true }
        }
        // Now and then a photo on the little wall changes.
        if !calm, isOpen, now - flipped > 0.3 {
            flipped = now
            for n in cards.indices where cards[n].kind == .everything && cards[n].all.count > cards[n].tiles.count {
                count += 1
                let t = Int(seeded(count, 1) * Double(cards[n].tiles.count)), item = cards[n].all[Int(seeded(count, 2) * Double(cards[n].all.count))]
                if hasPicture(item) { cards[n].tiles[t] = (item, now) }
            }
        }
        if isMoving, !isTravelling { for n in cards.indices { land(n) } }
        defer { isMoving = isTravelling }
        return isMoving || isTravelling || hasChanged || cards.contains { $0.tiles.contains { now - $0.since < 0.4 } }
    }

    /// You get to see a bit more of a video. And in your hand, a card stays the way it is.
    private func rest(_ n: Int) -> Double { n == held ? 1e9 : Menu.rest * (selected != n ? 1 : cover(n).map(isVideo) == true ? 1.3 : 0.4) }

    // MARK: Drawing

    func write(to out: UnsafeMutablePointer<Quad>, scale: Double, onlyHeld: Bool = false, sharp: (_ item: Int, _ pixels: Float) -> (picture: UInt32, sharpness: Float)) -> Int {
        var n = 0
        func put(_ item: Int, _ x: Double, _ y: Double, _ s: Double, _ detail: Double, _ corner: Double, _ light: Float) {
            let l = look(item)
            var q = Quad(x: Float(x), y: Float(y), width: Float(s), height: Float(s), color: Color.packed(0x1B1D22), average: l.average, aspect: l.aspect)
            q.corner = Float(corner); q.light = light
            if hasPicture(item) {
                q.detail = Float(detail); q.cell = UInt32(item) | (isVideo(item) ? Quad.video : 0)
                if detail >= 1, s * scale > 72 { (q.sharp, q.sharpness) = sharp(item, Float(s * scale)) }
            }
            out[n] = q
            n += 1
        }
        for k in pile where cards[k].side.value > 1 && now >= cards[k].start && (held == k) == onlyHeld {
            let c = cards[k], f = frame(k), light: Float = selected == nil || selected == k ? 1 : 0.62
            if c.kind == .everything {
                let pitch = f.width / Double(Menu.across)
                for (i, t) in c.tiles.enumerated() {
                    let col = i % Menu.across, row = i / Menu.across, isCorner = (col == 0 || col == Menu.across - 1) && (row == 0 || row == Menu.across - 1)
                    if !isCorner { put(t.item, f.minX + (Double(col) + 0.5) * pitch, f.minY + (Double(row) + 0.5) * pitch, pitch - 2, clamp(0.15 + (now - t.since) / 0.35), 0, light) }
                }
            } else if let item = cover(k) {
                // It breaks up into big pixels, and the next one comes out of them.
                let age = now - c.since, isLast = c.cover.count < 2 || cover(k, after: 1).map { !hasPicture($0) } ?? true
                put(item, f.midX, f.midY, f.width, calm ? 1 : clamp(0.16 + age / 0.42, 0.16, isLast ? 1 : max(0.16, (rest(k) - age) / Menu.fall)), Style.step(f.width), light)
            }
        }
        return n
    }

    /// The names under the cards.
    func drawNames(_ pen: Renderer.Pen) {
        let font = PixelFont.shared, u = Style.perch.text
        for (n, c) in cards.enumerated() where now >= c.start {
            let shown = isOpen ? clamp((now - c.start - 0.35) / 0.25) : 0
            guard shown > 0, held != n else { continue }
            let isChosen = selected == n, words = String(c.name.prefix(Int((shown * Double(c.name.count)).rounded(.up)))), number = c.all.count.formatted(.number.locale(Locale(identifier: "en")))
            var canvas = Canvas(width: 130, height: 26, originX: 65)
            font.write(words, -font.width(c.name) / 2, 1, selected == nil || isChosen ? Style.paper : 0x9B937C, on: &canvas)
            if shown == 1 { font.write(number, -font.width(number) / 2, 14, isChosen ? Style.inks[1] : Looks.now.scene == .plain ? 0x7A7058 : 0xD8C9A6, on: &canvas) }
            if Looks.now.scene != .plain { canvas.addEdge(Style.ink) }
            pen.canvas(canvas, id: 20 + n, at: CGPoint(x: c.x.value.rounded(), y: (c.y.value + c.side.value / 2 + 16).rounded()), pixel: u)
        }
    }
}
