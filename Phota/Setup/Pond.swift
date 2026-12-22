import CoreGraphics
import Foundation

/// Where the frog shows you around the first time: a pond at night, with a row of lily pads. Every pad is something to
/// set up. It hops from one to the next, and when something is done, the flower on that pad opens.
final class Pond {
    static let unit = 4.0
    /// From one pad to the next, and from the surface to the bottom of the screen.
    private static let gap = 184.0, deep = 136.0

    var calm = false
    private(set) var isOpen = false
    /// It's still there, or on its way down.
    var isThere: Bool { isOpen || level.value > 0.01 }
    private var size = CGSize.zero, now = 0.0
    private var level = Spring(0, response: 1.0, damping: 0.72), sky = 0.0

    private struct Pad { var dip = Spring(0, response: 0.52, damping: 0.34), bloomed: Double?, frame = -1, canvas = Pond.empty }
    private var pads: [Pad] = []
    /// Which pad is in the middle, and which one was. The water slides along while the frog is in the air.
    private(set) var at = 0
    private var from = 0.0, left = -9.0
    private struct Ring { var pad: Double, born: Double }
    private var rings: [Ring] = []
    private struct Spark { var pad: Int, born: Double, seed: Int }
    private var sparks: [Spark] = [], count = 0

    // MARK: Places

    /// A few pads on both sides where nothing happens, or it would be a very neat pond.
    private static let spare = 3
    private var pan: Double { calm ? Double(at) : mix(from, Double(at), seg((now - left) * 1000, Frog.Beat.hop.leave, Frog.Beat.hop.touch, .easeInOut)) }
    private var surface: Double { size.height - Pond.deep * level.value }
    private func x(_ i: Double) -> Double { size.width / 2 + (i - pan) * Pond.gap }
    private func bob(_ i: Int) -> Double { calm ? 0 : 1.7 * sin(now * 1.25 + Double(i) * 1.9) }
    private func dip(_ i: Int) -> Double { pads.indices.contains(i) ? pads[i].dip.value : 0 }

    /// Where its feet are on the pad in the middle, right now. And where that will be once everything is quiet.
    var seat: CGPoint { CGPoint(x: x(Double(at)).rounded(), y: (surface + 18 + bob(at) + dip(at)).rounded()) }
    var rest: CGPoint { CGPoint(x: (size.width / 2).rounded(), y: size.height - Pond.deep + 18) }
    /// The pad before the first one that counts, where it lands on its way in.
    var step: CGPoint { CGPoint(x: rest.x - Pond.gap, y: rest.y) }

    func frame(_ i: Int) -> CGRect { CGRect(x: x(Double(i)) - 72, y: surface - 26, width: 144, height: 66) }
    /// The pad under the pointer.
    func pad(at p: CGPoint) -> Int? { isOpen ? pads.indices.first { frame($0).contains(p) } : nil }

    // MARK: What happens

    func resize(_ size: CGSize) { self.size = size; drawn = -1 }

    func open(_ many: Int, at i: Int, done: Set<Int>) {
        isOpen = true
        pads = (0..<many).map { Pad(bloomed: done.contains($0) ? -9 : nil) }
        at = i; from = Double(i); left = -9
        level.response = 1.0; level.damping = 0.72; level.goal = 1
        if calm { level.jump(to: 1); sky = 1 }
        rings = []; sparks = []; drawn = -1
    }

    func close() { isOpen = false; level.response = 0.6; level.damping = 1; level.goal = 0; if calm { level.jump(to: 0); sky = 0 } }

    /// The frog leaves the ground now. The rest comes to it.
    func go(to i: Int) {
        from = pan; at = i; left = now
        if !calm { rings.append(Ring(pad: from, born: now + 0.19)) }
    }

    func land(on i: Int) {
        if pads.indices.contains(i) { pads[i].dip.speed += calm ? 0 : 130 }
        rings.append(Ring(pad: Double(i), born: now))
        // Its neighbours feel it too, a little.
        for k in [i - 1, i + 1] where pads.indices.contains(k) { pads[k].dip.speed -= calm ? 0 : 26 }
    }

    /// True if the flower wasn't open yet.
    @discardableResult
    func bloom(_ i: Int) -> Bool {
        guard pads.indices.contains(i), pads[i].bloomed == nil else { return false }
        pads[i].bloomed = now
        cheer(i)
        return true
    }
    func hasBloomed(_ i: Int) -> Bool { pads.indices.contains(i) && pads[i].bloomed != nil }

    /// A little fountain of pollen.
    func cheer(_ i: Int, after wait: Double = 0) {
        guard !calm else { return }
        for _ in 0..<9 { count += 1; sparks.append(Spark(pad: i, born: now + 0.10 + wait, seed: count)) }
        if wait == 0 { pads[i].dip.speed += 40 }
    }
    /// All the open flowers, one after the other.
    func cheerAll() { for (n, i) in pads.indices.filter({ pads[$0].bloomed != nil }).enumerated() { cheer(i, after: 0.12 + 0.09 * Double(n)) } }

    // MARK: Time

    private var beat: Int { calm ? 0 : Int(now * 8) }
    private var drawn = -1, wasPan = 0.0, wasLevel = 0.0
    var isLively: Bool { isThere && (!level.isSettled || now - left < 0.7 || !sparks.isEmpty || !rings.isEmpty || pads.contains { !$0.dip.isSettled }) }

    /// True if there's something new to see.
    func step(_ dt: Double) -> Bool {
        guard isThere else { return false }
        now += dt
        level.step(dt)
        sky = clamp(sky + (isOpen ? dt / 1.4 : -dt / 0.5))
        for i in pads.indices { pads[i].dip.step(dt) }
        rings.removeAll { now - $0.born > 1.5 }
        sparks.removeAll { now - $0.born > 0.95 }
        guard beat != drawn || isLively || pan != wasPan else { return false }
        if beat != drawn || pan != wasPan || !rings.isEmpty { draw() }
        drawn = beat; wasPan = pan
        return true
    }

    // MARK: The water

    private static func bytes(_ hex: UInt32) -> SIMD4<UInt8> { Color.bytes(Color.p3(hex)) }
    private static let foam = bytes(0x7FE0C4), light = bytes(0x2E9A8E), bands = [0x155F62, 0x104C51, 0x0C3A41, 0x092A31].map { bytes($0) }, glint = [0x1F7B79, 0x18666A, 0x124E56, 0x0D3B44].map { bytes($0) }, shine = bytes(0xE9DDBB), dull = bytes(0x7FA99B)
    private static let empty = Canvas(width: 1, height: 1)
    private var water = Canvas(width: 8, height: 8)

    private func draw() {
        let wide = Int((size.width / Pond.unit).rounded(.up)) + 1, high = Int(Pond.deep / Pond.unit) + 8
        if water.width != wide || water.height != high { water = Canvas(width: wide, height: high, originX: 0, originY: 5) } else { water.clear() }
        let t = Double(beat) / 8, slid = pan * Pond.gap / Pond.unit
        var tops = [Int](repeating: 0, count: wide)
        for x in 0..<wide {
            let s = Double(x) + slid, top = -Int((1.15 * sin(s * 0.085 + t * 1.0) + 0.85 * sin(s * 0.19 - t * 0.75 + 1)).rounded())
            tops[x] = top
            water.set(x, top, bytes: Pond.foam)
            // Foam comes and goes.
            water.set(x, top + 1, bytes: (x + Int(slid)) % 3 == beat / 4 % 3 ? Pond.foam : Pond.light)
            for y in top + 2..<high { water.set(x, y, bytes: Pond.bands[Pond.band(y - top, x + y)]) }
        }
        // Little streaks of light, each in its own lane.
        for n in 0..<26 {
            let lane = 5 + Int(seeded(n, 3) * 27), long = 3 + Int(seeded(n, 4) * 7), span = Double(wide + 30)
            var x = (seeded(n, 5) * span + t * (0.5 + seeded(n, 6)) - slid * (0.35 + 0.5 * Double(lane) / 30)).truncatingRemainder(dividingBy: span)
            if x < 0 { x += span }
            let isIn = Int(t * 1.5 + seeded(n, 7) * 9) % 5 != 0
            if isIn { for k in 0..<long { water.set(Int(x) - 15 + k, lane, bytes: Pond.glint[Pond.band(lane, 0)]) } }
        }
        // The moon, broken into stripes.
        if sky > 0.6 {
            let m = Int(moon.x / Pond.unit) + 5
            for y in stride(from: 4, to: 24, by: 2) {
                let half = Int((3.4 - Double(y) * 0.09 + 1.3 * sin(Double(y) * 1.9 + t * 2.2)).rounded()), shift = Int((1.4 * sin(Double(y) * 0.8 + t * 1.6)).rounded())
                if half > 0 { for x in m + shift - half..<m + shift + half { water.set(x, y, bytes: y < 11 ? Pond.shine : Pond.dull) } }
            }
        }
        for r in rings where now > r.born {
            let age = now - r.born, mid = Int((x(r.pad) / Pond.unit).rounded())
            for (n, wait) in [0.0, 0.22].enumerated() where age > wait {
                let a = age - wait, reach = Int(17 + a * 34), long = max(1, Int(6 - a * 4))
                guard a < 1.1 - Double(n) * 0.2 else { continue }
                for side in [-1, 1] { for k in 0..<long { let x = mid + side * (reach + k); if tops.indices.contains(x) { water.set(x, max(tops[x] + 2, 3 + n), bytes: Pond.foam); if a < 0.35 { water.set(x, max(tops[x] + 3, 4 + n), bytes: Pond.light) } } } }
            }
        }
    }

    /// The deeper, the darker. The edges in between are a checkerboard, like on an old computer.
    private static func band(_ y: Int, _ odd: Int) -> Int { let edges = [7, 15, 24], n = edges.count { y >= $0 }; return n < 3 && y == edges[n] - 1 && odd % 2 == 0 ? n + 1 : n }

    // MARK: Pads and flowers

    /// Four stages, from a bud to a flower.
    private static let flowers: [[String]] = [
        ["...p...", "..pPp..", "..pPp..", "..gPg..", "...g..."],
        ["...p...", ".ppPpp.", ".pPwPp.", ".gpPpg.", "...g..."],
        ["....p....", ".p.pwp.p.", ".pppwppp.", "ppPwywPpp", ".pPpppPp.", "..ggggg.."],
        [".....p.....", "..p.pwp.p..", ".wppwwwppw.", "ppwpyyypwpp", ".pPwyyywPp.", "..PpPPPpP..", "...ggggg..."],
    ]
    private static let paint: [Character: UInt32] = ["p": 0xFF8FB8, "P": 0xD94F9B, "w": 0xFFD3E2, "y": 0xFFC23C, "g": 0x24613A]

    private static func leaf(_ i: Int, _ flower: Int?) -> Canvas {
        var c = Canvas(width: 48, height: 24, originX: 24, originY: 14)
        let m = (i % 2 + 2) % 2 == 0 ? 1 : -1, half = flower == nil ? i == -1 ? 14 : 9 + (i * 5 % 4 + 4) % 4 : 18, a = Double(half), k = flower == nil ? 0.7 : 1
        c.oval(0, 2.2 * k, a, 3.9 * k, 0x0A2E34)
        c.oval(0, 1.3 * k, a, 3.5 * k, 0x24613A)
        c.oval(0, 0.6 * k, a - 0.6, 3.0 * k, 0x3FA045)
        // Some light on it, and veins.
        for x in 3..<half - 4 { c.set(-m * x, flower == nil ? -1 : -2, x % 5 == 4 ? nil : 0x7BD35A) }
        if flower != nil {
            c.set(-m * 3, -2, 0x3FA045); for x in stride(from: -half + 4, to: half - 5, by: 6) { c.set(x, 2, 0x2E8540); c.set(x + 1, 1, 0x2E8540) }
            // The slit every lily pad has.
            for d in 0..<6 { for y in -(d / 3)...(d / 3) { c.set(m * (half - 6 + d), 1 + y, nil) } }
        }
        guard let flower else { return c }
        let rows = flowers[flower], wide = rows[0].count, left = -m * 12 - wide / 2
        for (r, row) in rows.enumerated() { for (n, dot) in row.enumerated() { if let color = paint[dot] { c.set(left + n, r - rows.count + 2, color) } } }
        return c
    }
    private static let spares = [0, 1, 2, 3, 4, 5].map { leaf($0 - 3, nil) }

    private func stage(_ i: Int) -> Int { pads[i].bloomed.map { calm ? 3 : min(3, max(0, Int((now - $0) / 0.13))) } ?? 0 }

    // MARK: Drawing

    private var moon: CGPoint { CGPoint(x: size.width * 0.84, y: size.height * 0.14) }
    private static let crescent: Canvas = {
        var c = Canvas(width: 14, height: 14)
        c.oval(7, 7, 6.4, 6.4, 0xFFF3CF)
        for y in 0..<14 { for x in 0..<14 { let dx = Double(x) + 0.5 - 10.2, dy = Double(y) + 0.5 - 5.2; if dx * dx + dy * dy < 30 { c.set(x, y, nil) } } }
        return c
    }()

    func draw(_ pen: Renderer.Pen, _ pictures: Pictures) {
        guard isThere else { return }
        pen.quads(pictures) { out in
            // They come out one by one, and some of them twinkle.
            var n = 0
            for i in 0..<34 where seeded(i, 11) < sky {
                let k = calm ? 1 : Int(now * 1.6 + seeded(i, 12) * 40) % 9, isBig = i % 7 == 0
                guard k != 0 || i % 3 != 0 else { continue }
                let s = isBig ? 4.0 : 2.0, x = ((seeded(i, 13) * size.width - pan * 9) / 4).rounded() * 4, y = (seeded(i, 14) * size.height * 0.66 / 4).rounded() * 4 + 16
                out[n] = Quad(x: Float(x), y: Float(y), width: Float(s), height: Float(s), color: Color.packed(isBig ? 0xBFE9F5 : k < 3 ? 0x8F9396 : 0x4C5258)); n += 1
            }
            return n
        }
        if sky > 0.6 { pen.canvas(Pond.crescent, id: 51, at: CGPoint(x: (moon.x - pan * 6).rounded(), y: moon.y.rounded()), pixel: Pond.unit) }
        pen.canvas(water, id: 50, at: CGPoint(x: 0, y: surface.rounded()), pixel: Pond.unit)
        for i in -Pond.spare..<pads.count + Pond.spare {
            // The one it lands on first lies in line with the others.
            let isReal = pads.indices.contains(i), isInLine = isReal || i == -1, px = x(Double(i)) + (isInLine ? 0 : 60 * (seeded(i + 20, 8) - 0.5)), py = surface + (isInLine ? 14 : 22 + 34 * seeded(i + 20, 9)) + bob(i) + dip(i)
            guard px > -100, px < size.width + 100 else { continue }
            if isReal {
                let s = stage(i)
                if pads[i].frame != s { pads[i].frame = s; pads[i].canvas = Pond.leaf(i, s) }
                pen.canvas(pads[i].canvas, id: 90 + i, at: CGPoint(x: px.rounded(), y: py.rounded()), pixel: Pond.unit)
            } else { pen.canvas(Pond.spares[i < 0 ? i + 3 : i - pads.count + 3], id: i < 0 ? 105 + i : 105 + i - pads.count, at: CGPoint(x: px.rounded(), y: py.rounded()), pixel: Pond.unit) }
        }
        guard !sparks.isEmpty else { return }
        pen.quads(pictures) { out in
            var n = 0
            let colors = [0xFFC23C, 0xFFD3E2, 0xFF8FB8].map { Color.packed(UInt32($0)) }
            for s in sparks where now > s.born && n < 400 {
                let t = (now - s.born) / 0.85, m = s.pad % 2 == 0 ? 1.0 : -1.0, a = -Double.pi / 2 + (seeded(s.seed, 1) - 0.5) * 2.1, far = 46 + 50 * seeded(s.seed, 2)
                guard t < 1 else { continue }
                let x = self.x(Double(s.pad)) - m * 48 + cos(a) * far * t, y = surface - 4 + sin(a) * far * (t * 2 - t * t) + 26 * t * t, d = t < 0.6 ? 4.0 : 2.0
                out[n] = Quad(x: Float((x / 2).rounded() * 2), y: Float((y / 2).rounded() * 2), width: Float(d), height: Float(d), color: colors[s.seed % 3]); n += 1
            }
            return n
        }
    }
}
