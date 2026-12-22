import CoreGraphics
import Foundation

/// A golden cog in the corner of the main menu, above the notebook. The settings are behind it. It turns while you point at it.
final class Cog {
    static let size = CGSize(width: 78, height: 78)
    private static let unit = 3.0
    /// So many pictures from one tooth to the next.
    private static let turns = 6
    private var x = Spring(0, response: 0.45, damping: 0.76), y = Spring(0, response: 0.45, damping: 0.76), grown = Spring(0, response: 0.36, damping: 0.6), dip = Spring(0, response: 0.24, damping: 0.4)
    /// How fast it turns, and how far it is, in teeth.
    private var speed = Spring(0, response: 0.5, damping: 1), angle = 0.0
    private(set) var isOpen = false
    var calm = false
    private var drawn = -1, canvas = Canvas(width: 30, height: 30, originX: 15, originY: 15)
    private(set) var isHovered = false

    var place: CGPoint { CGPoint(x: x.goal, y: y.goal) }
    var frame: CGRect { CGRect(x: x.value - Cog.size.width / 2, y: y.value - Cog.size.height / 2, width: Cog.size.width, height: Cog.size.height) }

    func open(at p: CGPoint) { isOpen = true; x.jump(to: p.x); y.jump(to: p.y); grown.goal = 1; if calm { grown.jump(to: 1) } }
    func close() { isOpen = false; grown.goal = 0; if calm { grown.jump(to: 0) } }
    func move(to p: CGPoint, quickly: Bool = false) { x.response = quickly ? 0.09 : 0.45; y.response = x.response; x.goal = p.x; y.goal = p.y; if calm { x.jump(to: p.x); y.jump(to: p.y) } }
    func contains(_ p: CGPoint) -> Bool { isOpen && frame.insetBy(dx: -5, dy: -5).contains(p) }
    func knock(_ force: Double) { dip.speed += calm ? 0 : force }

    func step(_ dt: Double, pointer: CGPoint?) -> Bool {
        guard isOpen || grown.value > 0.01 else { return false }
        x.step(dt); y.step(dt); grown.step(dt); dip.step(dt)
        isHovered = pointer.map(contains) ?? false
        speed.goal = isHovered && !calm ? 1.8 : 0
        speed.step(dt)
        angle = (angle + max(0, speed.value) * dt).truncatingRemainder(dividingBy: 1)
        let look = Int(angle * Double(Cog.turns)) % Cog.turns * 2 + (isHovered ? 1 : 0)
        if look != drawn { drawn = look; draw(Double(look / 2) / Double(Cog.turns)); return true }
        return !(x.isSettled && y.isSettled && grown.isSettled && dip.isSettled)
    }

    private func draw(_ turn: Double) {
        let gold: UInt32 = 0xFFC23C, light: UInt32 = 0xFFE38A, dark: UInt32 = 0xB85A12, teeth = 8.0
        canvas.clear()
        for v in -13..<13 { for u in -13..<13 {
            let dx = Double(u) + 0.5, dy = Double(v) + 0.5, r = hypot(dx, dy)
            // Where between two teeth it is: 0 is the middle of a tooth, 0.5 the middle of a gap.
            let t = atan2(dy, dx) / (2 * .pi) * teeth - turn, off = abs(t - t.rounded())
            guard r < 9 || r < 12.2 && off * 2 * .pi / teeth * r < 2.3 else { continue }
            // The light comes from the top left, like on everything else here.
            let side = (dx + dy) / max(r, 1), isRim = r > 7.6
            canvas.set(u, v, isRim && side < -0.75 ? light : isRim && side > 0.75 ? dark : isHovered ? 0xFFD05E : gold)
        } }
        // The hole in the middle, with a green button in it.
        canvas.oval(0, 0, 5, 5, dark)
        canvas.oval(0, 0, 4, 4, Style.ink)
        canvas.oval(0, 0, 2, 2, 0x58C93B)
        canvas.addEdge(Style.ink)
    }

    func draw(_ pen: Renderer.Pen) {
        guard grown.value > 0.02 else { return }
        let u = max(0.2, (Cog.unit * grown.value * 2).rounded() / 2)
        pen.canvas(canvas, id: 43, at: CGPoint(x: x.value.rounded(), y: (y.value + dip.value).rounded()), pixel: abs(grown.value - 1) < 0.02 ? Cog.unit : u)
    }
}
