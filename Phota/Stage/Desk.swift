import CoreGraphics
import Foundation

/// Where everything lies on the main menu. You can pick up anything and put it somewhere else, and that's where it is next time.
final class Desk {
    /// Where you put things, as a part of the screen, so it still works on another one.
    private var places: [String: [Double]]
    private(set) var screen = CGSize.zero
    /// The button that puts everything back. It's only there if there's something to put back.
    private var rise = Spring(1, response: 0.4, damping: 0.62), press = Spring(0, response: 0.2, damping: 0.5)
    private var wasShown = false
    /// Dotted lines, while what you hold is in line with something else.
    private var lines: [(isUpright: Bool, at: Double, from: Double, to: Double)] = []
    var calm = false

    init() { places = Kept.store.dictionary(forKey: "desk") as? [String: [Double]] ?? [:] }

    func resize(_ size: CGSize) { screen = size }

    var isChanged: Bool { !places.isEmpty }

    /// Where something is: where you put it, or else its usual place.
    func place(_ id: String, usual: CGPoint, size: CGSize) -> CGPoint {
        guard let p = places[id], p.count == 2 else { return usual }
        return inside(CGPoint(x: p[0] * screen.width, y: p[1] * screen.height), size)
    }

    func put(_ id: String, at p: CGPoint) {
        places[id] = [p.x / max(1, screen.width), p.y / max(1, screen.height)]
        save()
    }

    func has(_ id: String) -> Bool { places[id]?.count == 2 }
    func forget(_ id: String) { places[id] = nil; save() }
    func reset() { places = [:]; save() }
    private func save() { Kept.store.set(places, forKey: "desk") }

    /// Nothing can get lost over the edge.
    func inside(_ p: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: clamp(p.x, size.width / 2 + 8, max(size.width / 2 + 8, screen.width - size.width / 2 - 8)).rounded(), y: clamp(p.y, size.height / 2 + 8, max(size.height / 2 + 8, screen.height - size.height / 2 - 8)).rounded())
    }

    // MARK: Room

    /// A free place for something new: close to a point, and in line with what's there already.
    func free(_ size: CGSize, near p: CGPoint, avoiding taken: [CGRect]) -> CGPoint {
        let w = size.width / 2, h = size.height / 2, gap = 22.0, edge = Style.margin
        let area = CGRect(x: edge + w, y: edge + h, width: max(0, screen.width - 2 * edge - size.width), height: max(0, screen.height - 2 * edge - size.height))
        func tidy(_ all: [Double], _ from: Double, _ to: Double) -> [Double] { Array(Set(all.map { $0.rounded() }.filter { $0 >= from - 0.5 && $0 <= to + 0.5 })).sorted() }
        let xs = tidy([area.minX, area.midX, area.maxX] + taken.flatMap { [$0.maxX + gap + w, $0.minX - gap - w, $0.midX, $0.minX + w, $0.maxX - w] }, area.minX, area.maxX)
        let ys = tidy([area.minY, area.midY, area.maxY] + taken.flatMap { [$0.maxY + gap + h, $0.minY - gap - h, $0.midY, $0.minY + h, $0.maxY - h] }, area.minY, area.maxY)
        var best = (cost: Double.infinity, at: CGPoint(x: area.midX, y: area.midY))
        for x in xs { for y in ys {
            // The right side first, and rather next to something than above it.
            var cost = abs(x - p.x) + abs(y - p.y) * 1.6 + (x < p.x ? 40 : 0)
            guard cost < best.cost else { continue }
            let me = CGRect(x: x - w, y: y - h, width: size.width, height: size.height).insetBy(dx: -9, dy: -9)
            for t in taken { let o = t.intersection(me); if !o.isNull { cost += 3000 + o.width * o.height; if cost >= best.cost { break } } }
            if cost < best.cost { best = (cost, CGPoint(x: x, y: y)) }
        } }
        return best.at
    }

    // MARK: In line

    /// Pulls what you hold a little, so it ends up in line with the other things or with the middle of the screen.
    func align(_ p: CGPoint, size: CGSize, with others: [CGRect]) -> CGPoint {
        lines = []
        let free = inside(p, size), reach = 9.0
        func best(_ mine: [(at: Double, off: Double)], _ theirs: [(at: Double, rect: CGRect)]) -> (shift: Double, at: Double, rect: CGRect)? {
            var found: (shift: Double, at: Double, rect: CGRect)?
            for m in mine { for t in theirs where abs(t.at - m.at) < min(reach, abs(found?.shift ?? .infinity)) { found = (t.at - m.at, t.at, t.rect) } }
            return found
        }
        let w = size.width / 2, h = size.height / 2, middle = CGRect(x: screen.width / 2, y: screen.height / 2, width: 0, height: 0)
        let x = best([(free.x, 0), (free.x - w, 0), (free.x + w, 0)], others.flatMap { [($0.midX, $0), ($0.minX, $0), ($0.maxX, $0)] } + [(middle.midX, middle)])
        let y = best([(free.y, 0), (free.y - h, 0), (free.y + h, 0)], others.flatMap { [($0.midY, $0), ($0.minY, $0), ($0.maxY, $0)] } + [(middle.midY, middle)])
        let q = CGPoint(x: free.x + (x?.shift ?? 0), y: free.y + (y?.shift ?? 0)), me = CGRect(x: q.x - w, y: q.y - h, width: size.width, height: size.height)
        if let x { lines.append((true, x.at, min(me.minY, x.rect.minY), max(me.maxY, x.rect.maxY))) }
        if let y { lines.append((false, y.at, min(me.minX, y.rect.minX), max(me.maxX, y.rect.maxX))) }
        return q
    }

    func letGo() { lines = [] }

    // MARK: The button

    private static let words = "reset", unit = Style.perch.text
    private var buttonSize: CGSize { CGSize(width: Double(PixelFont.shared.width(Desk.words) + 26) * Desk.unit, height: Double(Label.height) * Desk.unit) }
    var button: CGRect {
        let s = buttonSize
        return CGRect(x: screen.width - Style.margin - s.width, y: screen.height - 24 - s.height + rise.value * 80 + press.value, width: s.width, height: s.height)
    }

    func pressButton() { press.speed += 60 }

    /// True if something moved.
    func step(_ dt: Double, isShown: Bool) -> Bool {
        rise.goal = isShown && isChanged ? 0 : 1
        if calm { rise.jump(to: rise.goal) }
        rise.step(dt); press.step(dt)
        defer { wasShown = isShown }
        return !rise.isSettled || !press.isSettled || !lines.isEmpty || wasShown != isShown
    }

    func draw(_ pen: Renderer.Pen, _ pictures: Pictures) {
        if !lines.isEmpty {
            pen.quads(pictures) { out in
                var n = 0
                let color = Color.packed(Style.inks[1])
                for l in lines {
                    var at = l.from
                    while at <= l.to, n < 900 {
                        out[n] = Quad(x: Float(l.isUpright ? l.at : at), y: Float(l.isUpright ? at : l.at), width: 2, height: 2, color: color, light: 0.8)
                        n += 1; at += 8
                    }
                }
                return n
            }
        }
        guard rise.value < 0.98 else { return }
        var c = Canvas(width: 80, height: Label.height)
        let font = PixelFont.shared, w = font.width(Desk.words) + 26
        c.block(0..<w, 0..<Label.height, Style.paper)
        // An arrow that goes round.
        for (y, row) in ["..###.#", ".#...##", "#...###", "#......", "#.....#", ".#...#.", "..###.."].enumerated() { for (x, dot) in row.enumerated() where dot == "#" { c.set(6 + x, 4 + y, Style.tongue) } }
        font.write(Desk.words, 18, 4, Style.ink, on: &c)
        pen.canvas(c, id: 18, at: CGPoint(x: button.minX, y: button.minY), pixel: Desk.unit)
    }
}
