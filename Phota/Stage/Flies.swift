import CoreGraphics
import Foundation
import simd

/// Photos with wings. They buzz around the frog until its tongue finds them.
final class Flies {
    /// The size of a fly, and of one of its pixels, in points.
    private static let size = 40.0, dot = 4.0
    /// A right wing, up and down, as rows of pixels from the corner of the photo: how high, from where, how wide.
    private static let up = [(0.0, -1.0, 2.0), (1, 0, 2), (2, 0, 3), (3, 1, 2)], down = [(0.0, 0.0, 4.0), (-1, 0, 3)]

    private struct Fly {
        var item: Int, seed: Int
        var at: SIMD2<Double>, speed = SIMD2<Double>.zero
        var born: Double
        var isCaught = false
    }

    /// One that's being sucked in, spiralling.
    private struct Crumb { var item: Int, angle: Double, far: Double, start: Double, length: Double, size: Double }

    /// How a fly looks: the photo it carries.
    var picture: (Int) -> (aspect: Float, average: UInt32)? = { _ in nil }
    var onSwallow: () -> Void = {}

    private var flies: [Fly] = [], crumbs: [Crumb] = []
    private var prey: Int?, target = SIMD2<Double>.zero
    private var now = 0.0, count = 0, side = 1.0
    var isBusy: Bool { !flies.isEmpty || !crumbs.isEmpty || prey != nil }
    var number: Int { flies.count }

    func clear() { flies = []; crumbs = []; prey = nil }

    /// Flies in from outside the screen.
    func add(_ item: Int, around frog: Frog, screen: CGSize) {
        count += 1
        let angle = -Double.pi / 2 + (seeded(count, 3) - 0.5) * 4.2, far = hypot(screen.width, screen.height) / 2 + 40
        flies.append(Fly(item: item, seed: count, at: vector(frog.ground) + SIMD2(cos(angle) * far, sin(angle) * far - 60), born: now))
    }

    /// Points the tongue at a fly, on the other side than last time if there is one. False if none is close enough.
    func hunt(with frog: Frog) -> Bool {
        let mouth = mouth(frog)
        func best(_ side: Double) -> Int? {
            flies.indices.filter { !flies[$0].isCaught && now - flies[$0].born > 0.7 && (flies[$0].at.x - mouth.x) * side > 0 }
                .map { ($0, simd_distance(flies[$0].at, mouth)) }.filter { $0.1 > 70 && $0.1 < 460 }.min { $0.1 < $1.1 }?.0
        }
        guard let i = best(-side) ?? best(side) else { return false }
        prey = i
        side = flies[i].at.x < mouth.x ? -1 : 1
        target = flies[i].at
        frog.strike(side: clamp((target.x - mouth.x) / 160, -1, 1))
        return true
    }

    /// The rest goes in all at once.
    func inhale(_ more: [Int], into mouth: CGPoint, screen: CGSize, over seconds: Double) {
        let m = vector(mouth), edge = hypot(screen.width, screen.height) / 2
        for f in flies { let d = f.at - m; crumbs.append(Crumb(item: f.item, angle: atan2(d.y, d.x), far: simd_length(d), start: now, length: seconds * 0.55, size: Flies.size)) }
        for (n, item) in more.enumerated() {
            crumbs.append(Crumb(item: item, angle: seeded(n, 6) * .pi * 2, far: edge * (0.75 + 0.5 * seeded(n, 7)), start: now + seconds * 0.5 * seeded(n, 8), length: seconds * 0.5, size: 22 + 34 * seeded(n, 9)))
        }
        flies = []; prey = nil
    }

    func step(_ dt: Double, frog: Frog, screen: CGSize) {
        now += dt
        let middle = vector(frog.ground) - SIMD2(0, 50)
        let wide = min(430, screen.width * 0.36), high = min(330, screen.height * 0.36)
        for i in flies.indices where !flies[i].isCaught {
            let f = flies[i], t = now * (0.7 + 0.5 * seeded(f.seed, 1)) + Double(f.seed)
            let swing = -Double.pi / 2 + 1.75 * sin(t), out = 0.52 + 0.48 * seeded(f.seed, 2) + 0.10 * sin(t * 2.3)
            let goal = middle + SIMD2(cos(swing) * wide * out, sin(swing) * high * out) + SIMD2(18 * sin(now * 7.1 + Double(f.seed)), 12 * cos(now * 9.3 + Double(f.seed)))
            // They keep out of its face.
            let away = f.at - middle, near = simd_length(away), shy = near < 150 ? away / max(near, 1) * (150 - near) * 160 : .zero
            flies[i].speed += ((goal - f.at) * 26 - f.speed * 7.5 + shy) * dt
            flies[i].at += flies[i].speed * dt
        }
        if let i = prey {
            if let t = frog.time(in: .strike) {
                if t < Frog.Beat.strike.hit { target = mix(target, flies[i].at, 0.5) } else { flies[i].isCaught = true; flies[i].at = tip(frog) }
                if t >= Frog.Beat.strike.home { flies.remove(at: i); prey = nil; onSwallow() }
            } else {
                prey = nil
            }
        }
        crumbs.removeAll { now >= $0.start + $0.length }
    }

    private func mix(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ k: Double) -> SIMD2<Double> { a + (b - a) * k }

    private func vector(_ p: CGPoint) -> SIMD2<Double> { SIMD2(Double(p.x), Double(p.y)) }
    private func mouth(_ frog: Frog) -> SIMD2<Double> { vector(frog.mouth()) }

    /// The end of the tongue.
    private func tip(_ frog: Frog) -> SIMD2<Double> { mix(mouth(frog), target, frog.tongue) }

    // MARK: Drawing

    /// Flies pass behind the frog. The tongue, what's on it, and what's being sucked in are in front.
    func write(to out: UnsafeMutablePointer<Quad>, frog: Frog, inFront: Bool) -> Int {
        var n = 0
        func put(_ q: Quad) { out[n] = q; n += 1 }
        func dot(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ color: UInt32) { put(Quad(x: Float(x), y: Float(y), width: Float(w), height: Float(h), color: color)) }
        func photo(_ item: Int, _ p: SIMD2<Double>, _ size: Double) {
            guard let look = picture(item) else { return }
            var q = Quad(x: Float(p.x), y: Float(p.y), width: Float(size), height: Float(size), color: look.average, average: look.average, aspect: look.aspect, detail: 1, cell: UInt32(item))
            q.corner = Float(Style.step(size))
            put(q)
        }

        let wing = Color.packed(Style.wing), u = Flies.dot, half = Flies.size / 2
        for (i, f) in flies.enumerated() where i != prey && !inFront {
            for (high, from, wide) in Int((now * 24 + seeded(f.seed, 4) * 2)) % 2 == 0 ? Flies.up : Flies.down {
                for s in [-1.0, 1.0] { dot(f.at.x + s * (half + (from + wide / 2) * u), f.at.y - half - (high + 0.5) * u, wide * u, u, wing) }
            }
            photo(f.item, f.at, Flies.size)
        }
        guard inFront else { return n }
        for c in crumbs where now >= c.start {
            let k = (now - c.start) / c.length, e = k * k * k, m = mouth(frog)
            let angle = c.angle + 2.6 * e, far = c.far * (1 - e)
            photo(c.item, m + SIMD2(cos(angle), sin(angle)) * far, c.size * (1 - 0.7 * e))
        }
        if frog.tongue > 0.01, prey != nil { n += Limb.write(to: out + n, from: mouth(frog), to: tip(frog), frog: frog, color: Style.tongue) }
        if let i = prey { photo(flies[i].item, flies[i].at, Flies.size * (flies[i].isCaught ? 0.35 + 0.65 * frog.tongue : 1)) }
        return n
    }
}

/// A long, thin part of the frog: its tongue, or an arm that reaches for something. It's made of the frog's own pixels, two
/// wide, with a thicker end.
enum Limb {
    static func write(to out: UnsafeMutablePointer<Quad>, from: SIMD2<Double>, to: SIMD2<Double>, frog: Frog, color: UInt32) -> Int {
        var n = 0
        let way = to - from, length = simd_length(way), s = frog.size, color = Color.packed(color), ground = SIMD2(Double(frog.ground.x), Double(frog.ground.y))
        func dot(_ x: Double, _ y: Double, _ w: Double, _ h: Double) { out[n] = Quad(x: Float(x), y: Float(y), width: Float(w), height: Float(h), color: color); n += 1 }
        func snap(_ p: SIMD2<Double>) -> SIMD2<Double> { ((p - ground) / s).rounded(.down) * s + ground + s / 2 }
        let flat = abs(way.x) > abs(way.y)
        var last = SIMD2(Double.infinity, 0)
        for k in 0...Int(length / s * 1.5) {
            let p = snap(from + way * min(1, Double(k) * s / 1.5 / max(length, 1)))
            if p == last { continue }
            last = p
            dot(p.x + (flat ? 0 : s / 2), p.y + (flat ? s / 2 : 0), flat ? s : 2 * s, flat ? 2 * s : s)
        }
        let end = snap(to)
        dot(end.x, end.y, 3 * s, 5 * s); dot(end.x, end.y, 5 * s, 3 * s)
        return n
    }
}
