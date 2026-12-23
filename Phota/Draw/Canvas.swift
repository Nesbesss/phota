/// A tiny picture that is drawn pixel by pixel: the frog, and the label it sits on.
struct Canvas {
    let width: Int, height: Int
    /// Where (0, 0) is.
    let originX: Int, originY: Int
    /// RGBA, ready for the screen. A pixel is either there or not.
    private(set) var pixels: [SIMD4<UInt8>]

    private static var known: [UInt32: SIMD4<UInt8>] = [:]

    init(width: Int, height: Int, originX: Int = 0, originY: Int = 0) {
        self.width = width; self.height = height
        self.originX = originX; self.originY = originY
        pixels = Array(repeating: .zero, count: width * height)
    }

    /// One that was drawn somewhere else.
    init(width: Int, height: Int, pixels: [SIMD4<UInt8>]) { self.width = width; self.height = height; originX = 0; originY = 0; self.pixels = pixels }

    mutating func clear() { for i in pixels.indices { pixels[i] = .zero } }

    /// Colour nil wipes the pixel.
    mutating func set(_ x: Int, _ y: Int, _ color: UInt32?) {
        let px = x + originX, py = y + originY
        guard px >= 0, py >= 0, px < width, py < height else { return }
        guard let color else { pixels[py * width + px] = .zero; return }
        if let c = Canvas.known[color] { pixels[py * width + px] = c; return }
        let c = Color.bytes(Color.p3(color))
        Canvas.known[color] = c
        pixels[py * width + px] = c
    }

    /// The same, for a colour that is ready for the screen.
    mutating func set(_ x: Int, _ y: Int, bytes: SIMD4<UInt8>) {
        let px = x + originX, py = y + originY
        if px >= 0, py >= 0, px < width, py < height { pixels[py * width + px] = bytes }
    }

    /// Only its shape is left, in one colour.
    mutating func whiten(_ color: UInt32) { let c = Color.bytes(Color.p3(color)); for i in pixels.indices where pixels[i].w > 0 { pixels[i] = c } }

    /// Puts an edge around everything that's there, so it stands out on any background.
    mutating func addEdge(_ color: UInt32) {
        let c = Color.bytes(Color.p3(color)), old = pixels
        for y in 0..<height { for x in 0..<width where old[y * width + x].w == 0 {
            let i = y * width + x
            if x > 0 && old[i - 1].w > 0 || x < width - 1 && old[i + 1].w > 0 || y > 0 && old[i - width].w > 0 || y < height - 1 && old[i + width].w > 0 { pixels[i] = c }
        } }
    }

    /// The same, but you see it from the side: 1 is straight ahead, 0 is only its edge. That's how a card turns over.
    func turned(_ k: Double) -> Canvas {
        guard k < 0.99 else { return self }
        var c = self
        let w = max(2, Int((Double(width) * max(0, k)).rounded())), left = (width - w) / 2
        for y in 0..<height { for x in 0..<width { c.pixels[y * width + x] = x >= left && x < left + w ? pixels[y * width + (x - left) * width / w] : .zero } }
        return c
    }

    /// A little drawing: every # is a pixel.
    mutating func stamp(_ rows: [String], _ x: Int, _ y: Int, _ color: UInt32) {
        for (dy, row) in rows.enumerated() { for (dx, c) in row.utf8.enumerated() where c == 35 { set(x + dx, y + dy, color) } }
    }

    /// A filled ellipse row by row, which is how you get a clean pixel circle. Nothing is drawn above `top`.
    mutating func oval(_ cx: Int, _ cy: Double, _ a: Double, _ b: Double, _ color: UInt32, below top: Int = -99) {
        for y in Int((cy - b).rounded(.down))...Int((cy + b).rounded(.up)) where y >= top {
            let t = (Double(y) + 0.5 - cy) / b
            guard abs(t) < 1 else { continue }
            let half = Int((a * (1 - t * t).squareRoot()).rounded())
            for x in -half..<half { set(cx + x, y, color) }
        }
    }

    /// A block with corners cut like stairs.
    mutating func block(_ xs: Range<Int>, _ ys: Range<Int>, _ color: UInt32, step: Int = 1) {
        for y in ys { for x in xs {
            let ex = min(x - xs.lowerBound, xs.upperBound - 1 - x) / step, ey = min(y - ys.lowerBound, ys.upperBound - 1 - y) / step
            if ex + ey >= 2 { set(x, y, color) }
        } }
    }
}
