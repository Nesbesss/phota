import CoreGraphics
import Foundation

/// The frog's notebook, lying on the main menu. While the frog learns something about you, a pencil writes in it.
final class Book {
    static let size = CGSize(width: 76, height: 84)
    private static let unit = 3.0
    private var x = Spring(0, response: 0.45, damping: 0.76), y = Spring(0, response: 0.45, damping: 0.76), grown = Spring(0, response: 0.36, damping: 0.6), dip = Spring(0, response: 0.24, damping: 0.4)
    private(set) var isOpen = false
    var calm = false
    private var now = 0.0, wrote = -9.0, drawn = -1, canvas = Canvas(width: 34, height: 40, originX: 17, originY: 22)
    /// It doesn't know you yet, or it's busy getting to know you.
    var isNew = true, isWriting = false
    private(set) var isHovered = false

    var place: CGPoint { CGPoint(x: x.goal, y: y.goal) }
    var middle: CGPoint { CGPoint(x: x.value, y: y.value) }
    var frame: CGRect { CGRect(x: x.value - Book.size.width / 2, y: y.value - Book.size.height / 2, width: Book.size.width, height: Book.size.height) }

    func open(at p: CGPoint) { isOpen = true; x.jump(to: p.x); y.jump(to: p.y); grown.goal = 1; if calm { grown.jump(to: 1) } }
    func close() { isOpen = false; grown.goal = 0; if calm { grown.jump(to: 0) } }
    func move(to p: CGPoint, quickly: Bool = false) { x.response = quickly ? 0.09 : 0.45; y.response = x.response; x.goal = p.x; y.goal = p.y; if calm { x.jump(to: p.x); y.jump(to: p.y) } }
    func contains(_ p: CGPoint) -> Bool { isOpen && frame.insetBy(dx: -6, dy: -6).contains(p) }
    /// There's a new note.
    func jot() { wrote = now; dip.speed -= calm ? 0 : 90 }
    func knock(_ force: Double) { dip.speed += calm ? 0 : force }

    func step(_ dt: Double, pointer: CGPoint?) -> Bool {
        guard isOpen || grown.value > 0.01 else { return false }
        now += dt
        x.step(dt); y.step(dt); grown.step(dt); dip.step(dt)
        let over = pointer.map(contains) ?? false, isTurned = over != isHovered
        isHovered = over
        // It draws itself only when it looks different.
        let look = (isWriting || now - wrote < 1.2 ? Int(now / 0.12) % 8 + 10 : isNew ? Int(now / 0.5) % 2 : 2) * 2 + (over ? 1 : 0)
        if look != drawn || isTurned { drawn = look; draw(); return true }
        return !(x.isSettled && y.isSettled && grown.isSettled && dip.isSettled)
    }

    private func draw() {
        canvas.clear()
        let isBusy = isWriting || now - wrote < 1.2, green: UInt32 = 0x2C8F3F, light: UInt32 = 0x58C93B, dark: UInt32 = 0x173F2B
        // The pages stick out a bit, below and on the right.
        canvas.block(-10..<12, -11..<13, Style.paper)
        for k in [10, 12] { for x in -9..<11 { canvas.set(x, k - 1, 0xD8C9A6) } }
        for y in -10..<11 { canvas.set(10, y, 0xD8C9A6) }
        canvas.block(-11..<10, -12..<10, green)
        for y in -11..<9 { canvas.set(-10, y, dark); canvas.set(-8, y, isHovered ? light : 0x24613A) }
        // On the cover: the face of a frog.
        for (r, row) in [".gg....gg.", "gWWg..gWWg", "gWKggggWKg", "gggggggggg", "gKggggggKg", "ggKKKKKKgg", ".gggggggg."].enumerated() {
            for (c, dot) in row.enumerated() { let color: UInt32? = switch dot { case "g": light; case "W": Style.paper; case "K": Style.ink; default: nil }; if let color { canvas.set(-5 + c, -6 + r, color) } }
        }
        // A ribbon.
        for y in 10..<15 { canvas.set(5, y, Style.tongue); canvas.set(6, y, Style.tongue) }
        canvas.set(5, 15, Style.tongue)
        if isBusy {
            let k = drawn / 2 - 10, dx = [0, 1, 2, 3, 4, 3, 2, 1][k], dy = k % 2
            for (r, row) in [".....PP", "....MM.", "...YY..", "..YY...", ".YY....", "TT.....", "K......"].enumerated() {
                for (c, dot) in row.enumerated() { let color: UInt32? = switch dot { case "P": 0xFF8FA3; case "M": 0x8F9396; case "Y": 0xFFC23C; case "T": 0xD8C9A6; case "K": Style.ink; default: nil }; if let color { canvas.set(2 + dx + c, -9 + dy + r, color) } }
            }
            for x in -3..<(-3 + dx + 3) { canvas.set(x, 4, Style.paper) }
        } else if isNew {
            // It would like to get to know you.
            let up = drawn / 2 % 2
            canvas.block(3..<14, -20 - up..<(-8 - up), Style.tongue)
            for (r, row) in [".###.", "#...#", "...#.", "..#..", ".....", "..#.."].enumerated() { for (c, dot) in row.enumerated() where dot == "#" { canvas.set(6 + c, -17 - up + r, Style.paper) } }
        }
    }

    func draw(_ pen: Renderer.Pen) {
        guard grown.value > 0.02 else { return }
        let u = max(0.2, (Book.unit * grown.value * 2).rounded() / 2)
        pen.canvas(canvas, id: 41, at: CGPoint(x: x.value.rounded(), y: (y.value + dip.value).rounded()), pixel: abs(grown.value - 1) < 0.02 ? Book.unit : u)
    }
}
