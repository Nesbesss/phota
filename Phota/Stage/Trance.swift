import CoreGraphics
import Foundation
import simd

/// The first time the brain studies your photos. The frog closes its eyes, lets go of the ground and drifts over the
/// photos, which have become a blur that ripples around it. One by one they rise, circle it and sink into its head, and
/// it mumbles what it saw.
final class Trance {
    /// A photo on its way around the frog.
    private struct Moon { var item: Int, word: Int?, slot: Double; var from: SIMD2<Double>, fromSize: Double, born: Double; var fell: Double? }
    /// A word that rises like a bubble.
    private struct Murmur { var canvas: Canvas, born: Double, lane: Double, seed: Int }

    private static let moons = 7, orbit = SIMD2(248.0, 84.0), rise = 1.0, fall = 0.55, life = 2.7
    /// How big one pixel of the frog is up there, and of the words.
    private static let size = 8.0, letters = 3.0

    private var moons: [Moon] = [], murmurs: [Murmur] = []
    /// What the brain saw last, waiting for its turn in the air.
    private var seen: [(item: Int, word: Int?)] = []
    private var said: [Int] = []
    private var now = 0.0, lastRise = 0.0, lastFall = 0.0, lastWord = 0.0, count = 0
    private var home = CGPoint.zero, homeSize = 1.0, screen = CGSize.zero
    private(set) var isOn = false
    /// It stops taking photos in, and lets the last ones fall.
    private var isEnding = false

    var name: (Int) -> String = { _ in "" }
    /// The tile of an item on the wall, and the shape and colour of its picture.
    var tile: (Int) -> CGRect? = { _ in nil }
    var picture: (Int) -> (aspect: Float, average: UInt32)? = { _ in nil }
    /// A photo sinks in, a word comes out.
    var onSink: () -> Void = {}, onWord: (Int) -> Void = { _ in }

    /// Where the frog is.
    private(set) var place = CGPoint.zero
    private(set) var size = 1.0
    private var head: SIMD2<Double> { SIMD2(place.x, place.y - 9 * size) }

    func begin(from point: CGPoint, size: Double, screen: CGSize) {
        home = point; homeSize = size; self.screen = screen
        place = point; self.size = size
        now = 0; lastRise = 0; lastFall = 0; lastWord = 0
        moons = []; murmurs = []; seen = []; said = []
        isOn = true; isEnding = false
    }

    func end() { isEnding = true; lastFall = now; for i in moons.indices where moons[i].fell == nil { moons[i].fell = now + Double(i) * 0.045 } }
    func stop() { isOn = false; moons = []; murmurs = [] }
    var isBusy: Bool { isOn || !murmurs.isEmpty }
    func resize(_ size: CGSize) { screen = size }

    /// The frog has let go of the ground.
    var isUp: Bool { isOn && now > 1.62 }
    /// It could use another photo.
    var isHungry: Bool { isOn && !isEnding && seen.count < 24 }

    func isAbout(_ item: Int) -> Bool { seen.contains { $0.item == item } || moons.contains { $0.item == item } }

    /// The brain has looked at this one.
    func saw(_ item: Int, _ word: Int?) {
        guard isOn, !isEnding else { return }
        // Photos it has a word for are more fun than photos it hasn't.
        if word == nil, seen.count > 6 { return }
        seen.append((item, word))
        if seen.count > 30 { seen.removeFirst() }
    }

    // MARK: Time

    func step(_ dt: Double) {
        guard isBusy else { return }
        now += dt
        murmurs.removeAll { now - $0.born > Trance.life }
        guard isOn else { return }

        // Up it goes, and then it wanders over the whole screen, slowly, never quite the same way.
        let up = seg(now, 1.5, 3.6, travel), t = max(0, now - 1.5)
        let drift = CGPoint(x: screen.width / 2 + sin(t * 0.31) * screen.width * 0.19 + sin(t * 0.83) * 14, y: screen.height * 0.47 + sin(t * 0.47) * screen.height * 0.08 + sin(t * 1.85) * 9)
        place = CGPoint(x: mix(home.x, drift.x, up), y: mix(home.y, drift.y, up))
        size = mix(homeSize, Trance.size, up)

        guard up > 0.5 else { return }
        if !isEnding {
            if moons.count(where: { $0.fell == nil }) < Trance.moons, now - lastRise > (moons.count < Trance.moons ? 0.22 : 0.1), let next = pick() { lift(next) }
            if moons.count(where: { $0.fell == nil }) == Trance.moons, now - lastFall > 0.42, let i = moons.indices.filter({ moons[$0].fell == nil && now - moons[$0].born > Trance.rise + 0.8 }).min(by: { moons[$0].born < moons[$1].born }) {
                moons[i].fell = now
                lastFall = now
            }
        }
        for m in moons where m.fell.map({ now - $0 >= Trance.fall }) == true {
            onSink()
            if let w = m.word, !isEnding, now - lastWord > 0.62 { murmur(w) }
        }
        moons.removeAll { m in m.fell.map { now - $0 >= Trance.fall } == true }
    }

    /// The next photo to rise: one with a word it hasn't just said, if there is one.
    private func pick() -> (item: Int, word: Int?)? {
        let i = seen.lastIndex { s in s.word.map { !said.suffix(5).contains($0) } ?? false } ?? seen.indices.last
        return i.map { seen.remove(at: $0) }
    }

    private func lift(_ next: (item: Int, word: Int?)) {
        let from = tile(next.item) ?? CGRect(x: place.x, y: screen.height + 40, width: 20, height: 20)
        let used = Set(moons.filter { $0.fell == nil }.map(\.slot)), slot = (0..<Trance.moons).map(Double.init).first { !used.contains($0) } ?? 0
        moons.append(Moon(item: next.item, word: next.word, slot: slot, from: SIMD2(from.midX, from.midY), fromSize: from.width, born: now))
        if let w = next.word { said.append(w) }
        lastRise = now
    }

    private func murmur(_ word: Int) {
        let text = name(word), font = PixelFont.shared, w = font.width(text)
        var canvas = Canvas(width: w + 2, height: 13, originX: 1, originY: 1)
        // Light letters with a dark edge, so you can read them on any photo.
        for dy in -1...1 { for dx in -1...1 where dx != 0 || dy != 0 { font.write(text, dx, 1 + dy, Style.ink, on: &canvas) } }
        font.write(text, 0, 1, Style.paper, on: &canvas)
        count += 1
        murmurs.append(Murmur(canvas: canvas, born: now, lane: [-0.75, 0.8, -0.2, 0.45, -1, 1.05][count % 6], seed: count))
        lastWord = now
        onWord(count)
    }

    // MARK: Drawing

    private func position(_ m: Moon) -> (at: SIMD2<Double>, size: Double, isInFront: Bool) {
        let sink = m.fell.map { clamp((now - $0) / Trance.fall) } ?? 0, pull = sink * sink * sink
        let angle = m.slot / Double(Trance.moons) * .pi * 2 + now * 0.62 + pull * 2.6, depth = sin(angle)
        let around = SIMD2(cos(angle), depth) * Trance.orbit * (1 - pull)
        // The circle is tilted a little, and it breathes.
        let tilted = SIMD2(around.x, around.y - around.x * 0.12 + 5 * sin(now * 1.1 + m.slot))
        let up = seg(now, m.born, m.born + Trance.rise, .easeInOut), goal = head + tilted
        let lifted = m.from + (goal - m.from) * up - SIMD2(0, 90 * sin(up * .pi))
        return (lifted, mix(max(18, m.fromSize), 58 + 15 * depth, up) * (1 - 0.8 * pull), up < 1 || depth > 0)
    }

    func write(to out: UnsafeMutablePointer<Quad>, inFront: Bool) -> Int {
        var n = 0
        for m in moons.sorted(by: { position($0).size < position($1).size }) {
            let p = position(m)
            guard p.isInFront == inFront, let look = picture(m.item) else { continue }
            var q = Quad(x: Float(p.at.x), y: Float(p.at.y), width: Float(p.size), height: Float(p.size), color: look.average, average: look.average, aspect: look.aspect, detail: 1, cell: UInt32(m.item))
            q.corner = Float(Style.step(p.size))
            out[n] = q
            n += 1
        }
        return n
    }

    func drawWords(_ pen: Renderer.Pen) {
        for m in murmurs {
            let age = now - m.born, k = age / Trance.life
            var canvas = m.canvas
            // It appears letter by letter, and crumbles away.
            let shown = Int(age / 0.012), gone = seg(k, 0.72, 1, .linear)
            for y in 0..<canvas.height { for x in 0..<canvas.width where x > shown || seeded(y * 97 + x, Double(m.seed)) < gone { canvas.set(x - 1, y - 1, nil) } }
            let u = Trance.letters, sway = 7 * sin(age * 2.2 + Double(m.seed))
            pen.canvas(canvas, id: 8 + m.seed % 8, at: CGPoint(x: (place.x + m.lane * 165 - Double(canvas.width) / 2 * u + sway).rounded(), y: (place.y - 21 * Trance.size - 118 * k).rounded()), pixel: u)
        }
    }
}
