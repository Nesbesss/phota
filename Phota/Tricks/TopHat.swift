import CoreGraphics
import Foundation

/// A top hat on the main menu, next to the notebook. All its tricks are in there. It's only there if it knows one.
final class TopHat {
    static let size = CGSize(width: 84, height: 72)
    private static let unit = 3.0
    private var x = Spring(0, response: 0.45, damping: 0.76), y = Spring(0, response: 0.45, damping: 0.76), grown = Spring(0, response: 0.36, damping: 0.6), dip = Spring(0, response: 0.24, damping: 0.4), lift = Spring(0, response: 0.22, damping: 0.6)
    private(set) var isOpen = false
    var calm = false
    private var now = 0.0, glittered = -9.0, drawn = -1, canvas = Canvas(width: 36, height: 40, originX: 18, originY: 24)
    private(set) var isHovered = false

    var place: CGPoint { CGPoint(x: x.goal, y: y.goal) }
    var frame: CGRect { CGRect(x: x.value - TopHat.size.width / 2, y: y.value - TopHat.size.height / 2, width: TopHat.size.width, height: TopHat.size.height) }

    func open(at p: CGPoint) { isOpen = true; x.jump(to: p.x); y.jump(to: p.y); grown.goal = 1; if calm { grown.jump(to: 1) } }
    func close() { isOpen = false; grown.goal = 0; if calm { grown.jump(to: 0) } }
    func move(to p: CGPoint, quickly: Bool = false) { x.response = quickly ? 0.09 : 0.45; y.response = x.response; x.goal = p.x; y.goal = p.y; if calm { x.jump(to: p.x); y.jump(to: p.y) } }
    func contains(_ p: CGPoint) -> Bool { isOpen && frame.insetBy(dx: -5, dy: -5).contains(p) }
    /// There's a new trick in it.
    func glitter() { glittered = now; knock(90) }
    func knock(_ force: Double) { dip.speed += calm ? 0 : force }

    func step(_ dt: Double, pointer: CGPoint?) -> Bool {
        guard isOpen || grown.value > 0.01 else { return false }
        now += dt
        x.step(dt); y.step(dt); grown.step(dt); dip.step(dt)
        isHovered = pointer.map(contains) ?? false
        lift.goal = isHovered ? 5 : 0
        if calm { lift.jump(to: lift.goal) } else { lift.step(dt) }
        let shine = now - glittered < 3 ? Int(now / 0.16) % 6 + 1 : 0, look = Int(max(0, lift.value).rounded()) * 10 + shine
        if look != drawn { drawn = look; draw(up: Int(max(0, lift.value).rounded()), shine); return true }
        return !(x.isSettled && y.isSettled && grown.isSettled && dip.isSettled)
    }

    private func draw(up: Int, _ shine: Int) {
        let felt: UInt32 = 0x6A45A0, light: UInt32 = 0x8E68C6, dark: UInt32 = 0x3B2A5E, green: UInt32 = 0x58C93B
        canvas.clear()
        // Someone's in there.
        if up > 1 {
            let top = 9 - min(up, 5)
            for (r, row) in [".gggg..gggg.", "gWWWggggWWWg", "gWKKggggKKWg", "gWKKggggKKWg", "gggggggggggg"].prefix(10 - top).enumerated() {
                for (c, dot) in row.enumerated() { let color: UInt32? = switch dot { case "g": green; case "W": Style.paper; case "K": Style.ink; default: nil }; if let color { canvas.set(-6 + c, top + r, color) } }
            }
        }
        let d = -up
        canvas.block(-9..<9, (-13 + d)..<(-11 + d), felt)
        canvas.block(-8..<8, (-11 + d)..<(7 + d), felt)
        for y in -12..<7 { canvas.set(-7, y + d, light); canvas.set(-6, y + d, light); canvas.set(7, y + d, dark); canvas.set(6, y + d, dark) }
        for x in -8..<8 { canvas.set(x, -13 + d, light) }
        canvas.block(-8..<8, (2 + d)..<(6 + d), Style.tongue)
        for y in 2..<6 { canvas.set(7, y + d, 0xB3263A); canvas.set(6, y + d, 0xB3263A) }
        // The brim curls up on both sides.
        canvas.block(-13..<13, (7 + d)..<(10 + d), felt)
        for x in -13..<13 { canvas.set(x, 7 + d, light); canvas.set(x, 9 + d, dark) }
        for s in [-14, 13] { canvas.set(s, 6 + d, light); canvas.set(s, 7 + d, felt); canvas.set(s, 8 + d, dark) }
        canvas.addEdge(Style.ink)
        guard shine > 0 else { return }
        for (n, p) in [(-14, -10), (12, -14), (-11, -18), (14, -4), (2, -19), (-15, 0)].enumerated() {
            let k = (n + shine) % 3, color: UInt32 = n % 2 == 0 ? 0xFFC23C : Style.paper
            if k == 0 { continue }
            canvas.set(p.0, p.1, color)
            if k == 2 { for (a, b) in [(1, 0), (-1, 0), (0, 1), (0, -1)] { canvas.set(p.0 + a, p.1 + b, color) } }
        }
    }

    func draw(_ pen: Renderer.Pen) {
        guard grown.value > 0.02 else { return }
        let u = max(0.2, (TopHat.unit * grown.value * 2).rounded() / 2)
        pen.canvas(canvas, id: 42, at: CGPoint(x: x.value.rounded(), y: (y.value + dip.value).rounded()), pixel: abs(grown.value - 1) < 0.02 ? TopHat.unit : u)
    }
}
