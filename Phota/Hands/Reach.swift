import CoreGraphics
import Foundation
import simd

/// How it looks when the frog uses your Mac. The edge of the screen turns into a pond, its label hangs from the top as a
/// sign that says what it's doing, and the frog hops from one button to the next. It presses with its tongue.
final class Reach {
    /// Whether it has the mouse.
    private(set) var isOn = false
    /// What it's doing, and what for.
    private(set) var words = "", say = ""
    /// What it wears for that.
    private(set) var job: Frog.Job?
    var calm = false

    private(set) var now = 0.0
    private var stirred = 0.0
    private var tide = Spring(0, response: 0.6, damping: 0.72)

    /// The button or the box it's at. The corners around it slide from one to the next.
    private var box = (x: Spring(0, response: 0.2, damping: 0.8), y: Spring(0, response: 0.2, damping: 0.8), w: Spring(0, response: 0.2, damping: 0.8), h: Spring(0, response: 0.2, damping: 0.8))
    private(set) var target: CGRect?
    private var hasBox = false

    /// Something to sit on, wherever it goes. It floats up before the frog lands, and sinks when it leaves.
    private struct Pad { var at: CGPoint, born: Double, left: Double? }
    private var pads: [Pad] = []
    private struct Drop { var at: CGPoint, born: Double, seed: Int }
    private var drops: [Drop] = [], count = 0
    private var aim: CGPoint?

    /// It says go when the frog is there.
    private struct Way { var press: CGPoint?, start: Double, struck: Double?, go: () -> Void }
    private var way: Way?

    // MARK: Direction

    func rise(_ words: String) {
        if !isOn { stirred = now; hasBox = false; target = nil }
        isOn = true
        say = words
        tide.goal = 1
        if self.words.isEmpty { self.words = "let me see" }
    }

    func sink() {
        isOn = false
        tide.goal = 0; words = ""; job = nil; target = nil; hasBox = false; aim = nil
        for i in pads.indices where pads[i].left == nil { pads[i].left = now }
        way?.go(); way = nil
    }

    /// Waiting for your yes. The pond stays, but it's quiet.
    func rest() { target = nil; hasBox = false; aim = nil; job = nil; for i in pads.indices where pads[i].left == nil { pads[i].left = now } }

    func tell(_ words: String, wearing job: Frog.Job? = nil) { self.words = words; self.job = job; stirred = now }

    /// Hops to something on the screen, and presses it if it has to. `go` is for the engine: that's when it really happens.
    func reach(for r: CGRect, at p: CGPoint?, press: Bool, with frog: Frog, in room: CGSize, then go: @escaping () -> Void) {
        way?.go(); way = nil
        stirred = now
        // Something as big as a page is more a place than a button.
        let p = p ?? CGPoint(x: r.midX, y: r.midY), isBig = r.height > 170 || r.width > 900 && r.height > 90
        let r = isBig ? CGRect(x: p.x - 22, y: p.y - 14, width: 44, height: 28) : r
        let isSame = target.map { abs($0.midX - r.midX) < 4 && abs($0.midY - r.midY) < 4 } ?? false
        target = r
        frame(r)
        if isSame, !press { return go() }
        let there = Reach.seat(r, p, room)
        if hypot(there.x - frog.ground.x, there.y - frog.ground.y) > 6 {
            for i in pads.indices where pads[i].left == nil { pads[i].left = now + 0.08 }
            pads.append(Pad(at: there, born: now, left: nil))
            let far = hypot(there.x - frog.ground.x, there.y - frog.ground.y)
            frog.hop(to: there, size: Reach.size, height: clamp(far * 0.22, 24, 120))
        }
        aim = press ? p : nil
        way = Way(press: press ? p : nil, start: now, struck: nil, go: go)
    }

    /// Where it sits to reach something: on the edge of a wide box, and next to a small button, so you can still read what it presses.
    static func seat(_ r: CGRect, _ p: CGPoint, _ room: CGSize) -> CGPoint {
        let isWide = r.width > 190
        let x = isWide ? r.maxX - 34 : r.maxX + 62 < room.width ? r.maxX + 32 : r.minX - 32
        let y = isWide ? r.minY + 1 : max(r.maxY, r.midY + 16) - 1
        // Close to the top of the screen, below it.
        return CGPoint(x: clamp(x, 34, room.width - 34).rounded(), y: clamp(y < 84 ? r.maxY + 46 : y, 60, room.height - 10).rounded())
    }
    /// One of its pixels. It's a bit smaller than at home, because there's more to see.
    static let size = 3.0

    private func frame(_ r: CGRect) {
        let r = r.insetBy(dx: -6, dy: -5), old = hasBox
        for (s, v) in [(\Reach.box.x, r.minX), (\Reach.box.y, r.minY), (\Reach.box.w, r.width), (\Reach.box.h, r.height)] { if old, !calm { self[keyPath: s].goal = v } else { self[keyPath: s].jump(to: v) } }
        hasBox = true
    }

    /// It really clicked here.
    func splash(_ p: CGPoint) {
        // The tongue and the click are the same thing, so there's one splash.
        if let d = drops.last, now - d.born < 0.2, hypot(d.at.x - p.x, d.at.y - p.y) < 8 { return }
        count += 1
        stirred = now
        drops.append(Drop(at: p, born: now, seed: count))
    }

    /// A target that moves too fast for hopping: only the tongue goes.
    func snap(_ p: CGPoint, with frog: Frog) { aim = p; frog.strike(side: clamp((p.x - frog.ground.x) / 120, -1, 1)); splash(p) }

    /// How fast its time goes by. It hops quicker when there's a lot to do.
    func pace(_ frog: Frog) -> Double { isOn && (frog.isPlaying(.hop) || frog.isPlaying(.strike)) ? 1.9 : 1 }

    // MARK: Time

    /// True as long as something moves quickly.
    var isLively: Bool { way != nil || !drops.isEmpty || !tide.isSettled || pads.contains { now - $0.born < 0.4 || $0.left != nil } || hasBox && !(box.x.isSettled && box.y.isSettled && box.w.isSettled && box.h.isSettled) }
    /// The water moves in little steps, like everything that's made of pixels.
    var beat: Int { tide.value > 0.02 && !calm ? Int(now * 9) : 0 }
    var isThere: Bool { isOn || tide.value > 0.01 || !drops.isEmpty || !pads.isEmpty }
    /// It has been thinking for a while.
    var isIdle: Bool { now - stirred > 1.1 }

    func step(_ dt: Double, _ frog: Frog) {
        now += dt
        tide.step(dt); box.x.step(dt); box.y.step(dt); box.w.step(dt); box.h.step(dt)
        if calm { tide.jump(to: tide.goal) }
        drops.removeAll { now - $0.born > 0.55 }
        pads.removeAll { $0.left.map { now - $0 > 0.3 } ?? false }
        guard var w = way else { return }
        let hop = frog.time(in: .hop), isDown = hop.map { $0 >= Frog.Beat.hop.touch } ?? true
        if isDown || now - w.start > 0.9 {
            guard let p = w.press, !calm else { way = nil; return w.go() }
            if w.struck == nil {
                w.struck = now; way = w
                frog.strike(side: clamp((p.x - frog.ground.x) / 120, -1, 1))
            } else if (frog.time(in: .strike) ?? 999) >= Frog.Beat.strike.hit || now - w.struck! > 0.3 {
                way = nil
                splash(p)
                w.go()
            }
        }
    }

    // MARK: Drawing

    static let green: UInt32 = 0x58C93B, light: UInt32 = 0xA6EE7D, deep: UInt32 = 0x24613A
    private var isWet: Bool { tide.value > 0.02 }

    private func dot(_ out: UnsafeMutablePointer<Quad>, _ n: inout Int, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ c: UInt32) {
        guard n < 7000 else { return }
        out[n] = Quad(x: Float(x + w / 2), y: Float(y + h / 2), width: Float(w), height: Float(h), color: c); n += 1
    }

    /// Everything below the frog.
    func draw(_ pen: Renderer.Pen, _ pictures: Pictures, _ room: CGSize) {
        guard isThere else { return }
        pen.quads(pictures) { out in
            var n = 0
            if isWet { pond(out, &n, room) }
            if hasBox { corners(out, &n) }
            return n
        }
        for (i, p) in pads.enumerated() {
            let k = min((now - p.born) / 0.16, p.left.map { 1 - (now - $0) / 0.25 } ?? 1)
            guard k > 0.05 else { continue }
            pen.canvas(Reach.pads[min(3, Int(clamp(k) * 4))], id: 70 + i % 6, at: CGPoint(x: p.at.x, y: p.at.y), pixel: Reach.size)
        }
    }

    /// In front of the frog: its tongue, and the drops.
    func drawTongue(_ pen: Renderer.Pen, _ pictures: Pictures, _ frog: Frog) {
        if let aim, frog.isPlaying(.strike), frog.tongue > 0.01 {
            let m = frog.mouth(), k = frog.tongue
            pen.quads(pictures) { Limb.write(to: $0, from: SIMD2(m.x, m.y), to: SIMD2(mix(m.x, aim.x, k), mix(m.y, aim.y, k)), frog: frog, color: Style.tongue) }
        }
        guard !drops.isEmpty else { return }
        pen.quads(pictures) { out in
            var n = 0
            let u = 4.0, paper = Color.packed(Style.paper), water = Color.packed(Style.wing), ink = Color.packed(Style.ink)
            for d in drops {
                let t = (now - d.born) / 0.55, far = 10 + 34 * (1 - pow(1 - t, 3))
                for i in 0..<12 {
                    let a = Double(i) / 12 * 2 * .pi + seeded(d.seed, 1), reach = far * (0.7 + 0.5 * seeded(d.seed * 20 + i, 2)), s = t < 0.45 ? 2 * u : t < 0.8 ? u : u / 2
                    let x = ((d.at.x + cos(a) * reach) / u).rounded() * u, y = ((d.at.y + sin(a) * reach * 0.8 + 22 * t * t) / u).rounded() * u
                    dot(out, &n, x - s / 2 - 1.5, y - s / 2 - 1.5, s + 3, s + 3, ink)
                    dot(out, &n, x - s / 2, y - s / 2, s, s, i % 3 == 0 ? paper : water)
                }
            }
            return n
        }
    }

    /// Little waves along all four sides.
    private func pond(_ out: UnsafeMutablePointer<Quad>, _ n: inout Int, _ room: CGSize) {
        let u = 5.0, t = calm ? 0 : (now * 9).rounded(.down) / 9, k = clamp(tide.value, 0, 1.4)
        let green = Color.packed(Reach.green), light = Color.packed(Reach.light), deep = Color.packed(Reach.deep)
        func wave(_ s: Double, _ i: Int) -> Int { Int((k * (2.7 + 1.1 * sin(s * 0.030 + t * 1.5) + 0.9 * sin(s * 0.011 - t * 0.8 + 1.7) + 0.6 * sin(s * 0.071 + t * 2.3))).rounded()) }
        // From the edge to the inside: `put` turns that into a place on one of the sides.
        func side(_ length: Double, _ from: Double, _ put: (_ along: Double, _ deep: Double, _ high: Double, _ color: UInt32) -> Void) {
            for i in 0..<Int((length / u).rounded(.up)) {
                let s = Double(i) * u, h = wave(from + s, i)
                guard h > 0 else { continue }
                if h > 2 { put(s, 0, Double(h - 2) * u, deep) }
                if h > 1 { put(s, Double(max(0, h - 2)) * u, u, green) }
                put(s, Double(h - 1) * u, u, light)
                // Foam: every other one, and then only here and there.
                if (i + Int(t * 9) / 3) % 2 == 0 { put(s, Double(h) * u, u, green) }
                if (i * 7 + Int(t * 9) / 4) % 11 == 0 { put(s, Double(h + 2) * u, u, light) }
            }
        }
        side(room.width, 0) { s, d, h, c in dot(out, &n, s, d, u, h, c) }
        side(room.height, room.width) { s, d, h, c in dot(out, &n, room.width - d - h, s, h, u, c) }
        side(room.width, room.width + room.height) { s, d, h, c in dot(out, &n, room.width - s - u, room.height - d - h, u, h, c) }
        side(room.height, 2 * room.width + room.height) { s, d, h, c in dot(out, &n, d, room.height - s - u, h, u, c) }
    }

    /// Four corners around what it's at.
    private func corners(_ out: UnsafeMutablePointer<Quad>, _ n: inout Int) {
        let u = 3.0, x = (box.x.value / u).rounded() * u, y = (box.y.value / u).rounded() * u, w = max(8, (box.w.value / u).rounded()) * u, h = max(6, (box.h.value / u).rounded()) * u
        let long = min(5, w / u / 2 - 1) * u, tall = min(4, h / u / 2 - 1) * u
        for (color, more) in [(Color.packed(Style.ink), 2.0), (Color.packed(Reach.green), 0)] {
            for (cx, sx) in [(x, 1.0), (x + w, -1.0)] { for (cy, sy) in [(y, 1.0), (y + h, -1.0)] {
                func bar(_ a: Double, _ b: Double) { let l = min(cx, cx + sx * a), o = min(cy, cy + sy * b); dot(out, &n, l - more, o - more, a + 2 * more, b + 2 * more, color) }
                bar(long, u); bar(u, tall)
            } }
        }
    }

    /// A lily pad, floating up in four steps.
    private static let pads: [Canvas] = [4, 8, 11, 13].map { half in
        var c = Canvas(width: 34, height: 12, originX: 17, originY: 5)
        let a = Double(half), b = half < 8 ? 1.5 : half < 13 ? 2.4 : 3
        c.oval(0, 1.4, a, b, deep)
        c.oval(0, 0.6, a, b, 0x3FA045)
        if half > 9 {
            for x in -half + 3 ..< -half + 8 { c.set(x, 0, light) }
            // The slit that every lily pad has.
            for k in 0..<4 { c.set(half - 5 + k, 2 - k / 2, nil) }
        }
        c.addEdge(Style.ink)
        return c
    }
}
