import CoreGraphics
import Foundation

/// Everything the frog can do with its body at one instant. The values are smooth; the drawing snaps them to pixels.
struct Pose {
    /// Height above the ground, in pixels.
    var lift = 0.0
    /// Squash (< 1) and stretch (> 1).
    var stretch = 1.0
    /// Leaning sideways, in degrees.
    var lean = 0.0
    /// Where the pupils point, each -1 to 1.
    var lookX = 0.0, lookY = 0.0
    /// 0 wide open, 1 closed.
    var lids = 0.0
    /// 0 closed, 1 wide open.
    var mouth = 0.0
    /// The throat balloon, 0 to 1.
    var throat = 0.0
    /// How much it has eaten, 0 to 1.
    var fat = 0.0
    /// Holding its breath, 0 to 1. The eyes squeeze shut.
    var cheeks = 0.0
    /// The eyes sinking in: frogs really do swallow with their eyes.
    var sink = 0.0
    /// In the air, the legs hang.
    var inAir = false
    var tongueOut = false
    /// A step to the side, in pixels, and turning around, from 0 to 1.
    var slide = 0.0, spin = 0.0
    /// Arms in the air.
    var armLeft = false, armRight = false
    /// Headphones and sunglasses. They come down from above: 0 is not there, 1 is where they belong.
    var phones = 0.0, shades = 0.0
    /// Hats come down from above too. And what it holds, a bit to the side or up.
    var hats: [(part: String, down: Double)] = [], holds: [(part: String, x: Int, y: Int)] = []
    /// Its tail, as long as it has one: how far along it is in its swing, and how wide it swings.
    var tail = 0.0, wag = 1.0
    /// It holds something up with both hands.
    var lifts = false
}

/// Puts the parts of frog.svg together for a pose.
struct FrogArt {
    private let art: PixelSVG
    private var green, dark, yellow, ink, red, balloon: UInt32
    /// The parts of its body in another colour. Hats stay the way they are.
    private var body: [String: [Pixel]] = [:]
    private let usual: (green: UInt32, dark: UInt32, yellow: UInt32, balloon: UInt32)
    /// How old it looks. And while it grows, you only see its shape.
    var age = Growth.Age.grown, isFlash = false
    /// Without legs it lies lower.
    private var low: Int { age == .tadpole ? 2 : age == .little ? 1 : 0 }
    /// For its arms, when they are drawn somewhere else.
    var skin: UInt32 { green }

    /// The frog's own tiny screen. (0, 0) is the pixel right under the middle of its feet.
    static let canvas = Canvas(width: 48, height: 44, originX: 24, originY: 38)

    init(svg: Data) {
        art = PixelSVG(data: svg)
        let skin = art["head"][0].color
        green = skin
        dark = art["leg-left"][0].color
        yellow = art["belly"].first { $0.color != skin }!.color
        ink = art["mouth"][0].color
        red = art["tongue"][0].color
        balloon = art["throat"][0].color
        usual = (green, dark, yellow, balloon)
    }

    private func part(_ id: String) -> [Pixel] { body[id] ?? art[id] }

    /// Gives it another colour.
    mutating func paint(_ skin: Looks.Skin) {
        body = [:]
        (green, dark, yellow, balloon) = usual
        guard let p = skin.paint else { return }
        let swap = [usual.green: p.skin, usual.dark: p.dark, usual.yellow: p.belly, usual.balloon: p.throat]
        for id in ["belly", "leg-left", "leg-right", "hand-left", "hand-right", "jump-left", "jump-right", "chin", "head", "arm-left", "arm-right", "throat"] {
            body[id] = art[id].map { Pixel(x: $0.x, y: $0.y, color: swap[$0.color] ?? $0.color) }
        }
        // The shadow of a hat lies on its skin, and its hands are on what it holds.
        for (id, dots) in art.parts where body[id] == nil && dots.contains(where: { $0.color == usual.green || $0.color == usual.dark }) {
            body[id] = dots.map { Pixel(x: $0.x, y: $0.y, color: $0.color == usual.green ? p.skin : $0.color == usual.dark ? p.dark : $0.color) }
        }
        if skin == .albino { for id in ["pupil-left", "pupil-right"] { body[id] = art[id].map { Pixel(x: $0.x, y: $0.y, color: 0xB3263A) } } }
        (green, dark, yellow, balloon) = (p.skin, p.dark, p.belly, p.throat)
    }

    /// Behind it, and never still.
    private func tail(_ p: Pose, _ g: Grid, _ s: inout Canvas) {
        let long = switch age { case .tadpole: 11; case .legs: 8; case .little: 3; case .grown: 0 }
        guard long > 0 else { return }
        for i in 0..<long {
            let k = Double(i) / Double(max(1, long - 1)), wide = age == .tadpole ? [3, 4, 5, 5, 5, 4, 4, 3, 3, 2, 1][i] : age == .legs ? [3, 3, 4, 3, 3, 2, 2, 1][i] : [2, 2, 1][i]
            let up = sin(p.tail - k * 2.4) * (0.4 + 2.6 * k) * p.wag - (age == .little ? 0 : 1.5 * k), y = -4 + Int((up + (p.inAir ? 2.5 * k : 0)).rounded()), x = 6 + i + g.shift + g.spread
            for d in 0..<wide { let at = y - wide / 2 + d; s.set(x, at, age == .tadpole && i > 1 && (d == 0 || d == wide - 1) ? balloon : d == wide - 1 ? dark : green) }
        }
    }

    /// The pose in whole pixels.
    private struct Grid {
        /// How far the head has moved down and sideways, how far the jaw has dropped, how far the cheeks stick out.
        let head, shift, jaw, puff: Int
        /// The belly: half its width and half its height.
        let a, b: Double
        let spread: Int

        init(_ p: Pose, low: Int = 0) {
            a = (6.5 + 8.5 * p.fat) / pow(p.stretch, 0.6)
            b = (4 + 5.5 * p.fat) * p.stretch
            head = Int(((1 - p.stretch) * 13 - 6.8 * p.fat).rounded()) + low
            shift = Int((p.lean / 5).rounded())
            jaw = Int((p.mouth * 5).rounded())
            puff = Int((p.cheeks * 2).rounded())
            spread = max(0, Int((a - 7).rounded()))
        }
    }

    /// The middle of the mouth, in pixels from the ground point.
    func mouth(_ p: Pose) -> CGPoint {
        let g = Grid(p, low: low)
        return CGPoint(x: Double(g.shift), y: -5.5 + Double(g.head) + Double(g.jaw) / 2)
    }

    func draw(_ p: Pose, into s: inout Canvas) {
        s.clear()
        defer { if isFlash { s.whiten(Style.paper) } }
        let g = Grid(p, low: low)
        func put(_ id: String, _ dx: Int = 0, _ dy: Int = 0) { for q in part(id) { s.set(q.x + dx, q.y + dy, q.color) } }

        tail(p, g, &s)
        // The belly. Drawn by hand when it's empty, a ball once it has eaten.
        if p.fat > 0.06 {
            s.oval(0, -g.b - 0.4, g.a, g.b, green)
            s.oval(0, -g.b + 0.4, g.a - 1.2, g.b - 1, yellow, below: g.head - 6)
        } else if age == .tadpole {
            // Round below, because there's nothing to stand on.
            let y = -5 + g.head
            for (n, half) in [7, 6, 4].enumerated() { for x in -half..<half { s.set(x + g.shift, y + n, n == 2 ? dark : abs(Double(x) + 0.5) > Double(half - 1) ? green : yellow) } }
        } else {
            let top = part("belly").map(\.y).min()!
            for k in 0..<max(0, -g.head) { for q in part("belly") where q.y == top { s.set(q.x + g.shift, q.y - 1 - k, q.color) } }
            put("belly")
        }

        let legs = p.inAir ? "jump" : "leg"
        if age != .tadpole { put("\(legs)-left", -g.spread); put("\(legs)-right", g.spread) }
        // Arms come last.
        if age.rawValue >= Growth.Age.little.rawValue {
            if p.lifts { lift(-1, g, &s); lift(1, g, &s) } else {
                if p.armLeft { put("arm-left", g.shift - g.spread, g.head) } else { put("hand-left", -g.spread / 2) }
                if p.armRight { put("arm-right", g.shift + g.spread, g.head) } else { put("hand-right", g.spread / 2) }
            }
        }

        // The balloon swells between the chin and the ground.
        if p.throat > 0.12 { s.oval(g.shift, -3 + Double(g.head) * 0.6, 1 + 4.4 * p.throat, 0.6 + 2.2 * p.throat, balloon) }

        // The head. An open mouth is a dark gap between it and the chin.
        for y in 0..<g.jaw { for x in -8..<8 { s.set(x + g.shift, y - 5 + g.head, x > -7 && x < 6 ? ink : green) } }
        put("chin", g.shift, g.head + g.jaw)
        put("head", g.shift, g.head)
        for w in 0..<g.puff { for y in (w - 8)...(-5 - w) { s.set(-9 - w + g.shift, y + g.head, green); s.set(8 + w + g.shift, y + g.head, green) } }
        // Turning around, its face slides over its head and disappears behind it.
        let side = sin(p.spin * 2 * .pi), isAway = cos(p.spin * 2 * .pi) < -0.2, face = Int((side * 7).rounded())
        if isAway {
            for x in [-4, 2] { for d in 0..<2 { s.set(x + d + g.shift - face / 2, -8 + g.head, dark) } }
        } else if g.jaw == 0 {
            for q in part("mouth") where abs(q.x + face) < 8 { s.set(q.x + g.shift + face, q.y + g.head, q.color) }
        } else {
            for x in -6..<6 { s.set(x + g.shift, -6 + g.head, ink) }
            if g.jaw > 1, !p.tongueOut { for x in -3..<3 { s.set(x + g.shift, g.jaw - 6 + g.head, red) } }
            if g.jaw > 3, !p.tongueOut { for x in -2..<2 { s.set(x + g.shift, g.jaw - 7 + g.head, red) } }
        }
        if !isAway { eyes(p, g, face, &s) }
        func drop(_ id: String, _ k: Double) { if k > 0.05 { put(id, g.shift, g.head - Int(((1 - k) * 18).rounded())) } }
        drop("phones", p.phones)
        if !isAway { drop("shades", p.shades) }
        for h in p.hats { drop(h.part, h.down) }
        for h in p.holds { put(h.part, g.shift + h.x, g.head + h.y) }
    }

    /// Straight up, with something on its hands.
    private func lift(_ side: Int, _ g: Grid, _ s: inout Canvas) {
        for (n, x) in [8, 9, 9, 10, 10, 10, 10, 10, 10, 9].enumerated() { for d in 0..<2 { s.set((side > 0 ? x + d : -x - d - 1 + 0) + g.shift + side * g.spread, -4 - n + g.head, green) } }
        for x in 8..<12 { s.set((side > 0 ? x : -x - 1) + g.shift + side * g.spread, -14 + g.head, green) }
    }

    private func eyes(_ p: Pose, _ g: Grid, _ face: Int, _ s: inout Canvas) {
        var dy = g.head
        if p.sink > 0.5 {
            // The bulges drop by a pixel.
            for q in part("head") where q.y == -13 { s.set(q.x + g.shift, q.y + dy, nil); s.set(q.x + g.shift, q.y + dy + 1, green) }
            for x in [-7, -3, 2, 6] { s.set(x + g.shift, -12 + dy, nil) }
            dy += 1
        }
        for side in ["left", "right"] {
            let white = part("eye-\(side)"), pupil = part("pupil-\(side)")
            let left = white.map(\.x).min()!, top = white.map(\.y).min()!, size = white.map(\.y).max()! - top + 1
            func dot(_ x: Int, _ y: Int, _ color: UInt32) { if abs(left + x + face) < 8 { s.set(left + x + g.shift + face, top + y + dy, color) } }

            // Squeezed shut, like > <
            if p.cheeks > 0.4 {
                for y in 0..<size { for x in 0..<2 { let x = x + (y == 1 ? 1 : 0); dot(side == "left" ? x : size - 1 - x, y, ink) } }
                continue
            }
            let covered = Int((p.lids * Double(size)).rounded())
            if covered >= size {
                for x in 0..<size { dot(x, size - 1, ink) }
                continue
            }
            for q in white where q.y - top >= covered { dot(q.x - left, q.y - top, q.color) }
            // The pupil only has a few places to be, so it clicks from one to the next.
            let px = pupil.map(\.x).min()!, py = pupil.map(\.y).min()!, room = Double(size - (pupil.map(\.x).max()! - px + 1))
            let ox = Int(((p.lookX + 1) / 2 * room).rounded()), oy = Int(((p.lookY + 1) / 2 * room).rounded())
            for q in pupil where q.y - py + oy >= covered { dot(q.x - px + ox, q.y - py + oy, q.color) }
        }
    }
}
