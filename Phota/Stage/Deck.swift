import CoreGraphics
import Foundation
import simd

/// The music card: a small record player. The record is the cover of what's playing, the needle walks inwards with the
/// song, and you can press its buttons, spin the record by hand, or carry the whole thing somewhere else.
final class Deck {
    enum Part: Equatable { case record, back, play, next, bar, volume, words, body }

    /// A record: the cover as a tiny picture, and the colour that suits it.
    struct Record {
        static let side = 64
        var song: Song
        var dots: [SIMD4<UInt8>], ink: UInt32, hasCover: Bool

        /// Without a cover it's green, like the frog.
        init(_ song: Song, cover: CGImage? = nil) {
            self.song = song
            hasCover = cover != nil
            if let cover {
                dots = Decode.pixels(cover, width: Record.side, height: Record.side)
                ink = Deck.lively(Style.inks[Color.ink(of: dots)])
            } else {
                let a = Color.bytes(Color.p3(0x58C93B)), b = Color.bytes(Color.p3(0x2C8F3F)), n = Record.side
                dots = (0..<n * n).map { i in (i % n / 8 + i / n / 8) % 2 == 0 ? a : b }
                ink = Style.inks[1]
            }
        }
    }

    /// The card is this many pixels, and one pixel is this big.
    static let wide = 200, high = 80, unit = 2.0
    static var size: CGSize { CGSize(width: Double(wide) * unit, height: Double(high) * unit) }
    /// The middle of the turntable, the size of a record, where the arm is fixed, and how long that is.
    private static let hub = (x: 41, y: 40), radius = 33, pivot = (x: 85.0, y: 11.0), arm = 48.0
    private static let left = 98, room = 92

    private var x = Spring(0, response: 0.5, damping: 0.76), y = Spring(0, response: 0.5, damping: 0.76), grown = Spring(0, response: 0.42, damping: 0.72)
    private var dip = Spring(0, response: 0.24, damping: 0.4)
    private(set) var isOpen = false
    var calm = false

    /// What's on the turntable, and where that is on its way there: as steps from its place, and how big.
    private(set) var record: Record?
    private var flight: (from: CGPoint, side: Double, start: Double, isSquare: Bool)?
    private var isGone = false
    private var angle = 0.0, spin = Spring(0, response: 0.55, damping: 1), needle = Spring(0, response: 0.4, damping: 0.8)
    private var paint = Spring(1, response: 0.5, damping: 1), old: UInt32 = Style.inks[1]
    private(set) var hovered: Part?, pressed: Part?
    private var now = 0.0, titled = 0.0

    /// What the card shows. It's only drawn again when this changes.
    private struct Look: Equatable { var ink: UInt32, title, artist: String, shift: Int, isPlaying: Bool, fill: Int, volume: Int, hovered: Part?, pressed: Part?, time: String }
    private var look: Look?, body = Canvas(width: Deck.wide, height: Deck.high), disc = Canvas(width: 68, height: 68, originX: 34, originY: 34), arm = Canvas(width: 100, height: Deck.high)

    // MARK: Places

    var frame: CGRect { let k = grown.value; return CGRect(x: x.value - Deck.size.width / 2 * k, y: y.value + dip.value - Deck.size.height / 2 * k, width: Deck.size.width * k, height: Deck.size.height * k) }
    /// Where it will be once it stops moving.
    var place: CGPoint { CGPoint(x: x.goal, y: y.goal) }
    /// The frog sits on top, next to the record.
    func seat() -> CGPoint { CGPoint(x: x.value + 64, y: y.value + dip.value - Deck.size.height / 2 * grown.value + 4) }
    var restingSeat: CGPoint { CGPoint(x: x.goal + 64, y: y.goal - Deck.size.height / 2 + 4) }
    /// The middle of the turntable on the screen.
    var hub: CGPoint { let f = frame, u = Deck.unit * grown.value; return CGPoint(x: f.minX + Double(Deck.hub.x) * u, y: f.minY + Double(Deck.hub.y) * u) }

    func contains(_ p: CGPoint) -> Bool { isOpen && grown.goal > 0 && frame.contains(p) }

    /// What's under a point.
    func part(at p: CGPoint) -> Part? {
        guard contains(p) else { return nil }
        let q = pixel(p)
        if hypot(q.x - Double(Deck.hub.x), q.y - Double(Deck.hub.y)) < Double(Deck.radius) { return .record }
        let l = Double(Deck.left)
        if q.y > 49, q.x > l - 6 { return q.x < l + 16 ? .back : q.x < l + 40 ? .play : q.x < l + 58 ? .next : q.x > l + 62 ? .volume : .body }
        if q.y > 36, q.y <= 49, q.x > l - 4 { return .bar }
        return q.x > l - 6 ? .words : .body
    }

    /// Roughly where a part is, for those who can't see it.
    func frame(of part: Part) -> CGRect {
        let l = Double(Deck.left), r: CGRect = switch part {
        case .back: CGRect(x: l - 6, y: 50, width: 22, height: 26)
        case .play: CGRect(x: l + 16, y: 50, width: 24, height: 26)
        case .next: CGRect(x: l + 40, y: 50, width: 18, height: 26)
        case .bar: CGRect(x: l - 4, y: 37, width: Double(Deck.room) + 8, height: 12)
        case .volume: CGRect(x: l + 62, y: 50, width: 32, height: 26)
        case .record: CGRect(x: Double(Deck.hub.x) - Double(Deck.radius), y: Double(Deck.hub.y) - Double(Deck.radius), width: 2 * Double(Deck.radius), height: 2 * Double(Deck.radius))
        case .words, .body: CGRect(x: l - 4, y: 4, width: Double(Deck.room) + 8, height: 32)
        }
        return CGRect(x: frame.minX + r.minX * Deck.unit, y: frame.minY + r.minY * Deck.unit, width: r.width * Deck.unit, height: r.height * Deck.unit)
    }

    private func pixel(_ p: CGPoint) -> CGPoint { let f = frame, u = Deck.unit * max(0.1, grown.value); return CGPoint(x: (p.x - f.minX) / u, y: (p.y - f.minY) / u) }
    /// How far along the song a point on the bar is, and how loud a point on the volume is.
    func along(_ p: CGPoint) -> Double { clamp((pixel(p).x - Double(Deck.left)) / Double(Deck.room)) }
    func loudness(_ p: CGPoint) -> Double { clamp((pixel(p).x - Double(Deck.left + 63)) / 29) }
    /// The direction of a point, seen from the middle of the record.
    func turn(_ p: CGPoint) -> Double { let h = hub; return atan2(p.y - h.y, p.x - h.x) }

    // MARK: Coming and going

    func open(at p: CGPoint) {
        isOpen = true
        x.jump(to: p.x); y.jump(to: p.y)
        grown.response = 0.42; grown.damping = 0.62
        grown.goal = 1
        if calm { grown.jump(to: 1) } else { y.value = p.y + 90 }
    }

    func close() {
        isOpen = false
        grown.response = 0.2; grown.damping = 1; grown.goal = 0
        hovered = nil; pressed = nil
        if calm { grown.jump(to: 0) }
    }

    func move(to p: CGPoint, quickly: Bool = false) {
        x.response = quickly ? 0.09 : 0.5; y.response = quickly ? 0.09 : 0.5
        x.goal = p.x; y.goal = p.y
        if calm { x.jump(to: p.x); y.jump(to: p.y) }
    }

    func lift(_ isHeld: Bool) { grown.response = 0.25; grown.damping = 0.6; grown.goal = isHeld ? 1.05 : isOpen ? 1 : 0; if calm { grown.jump(to: grown.goal) } }
    func knock(_ force: Double) { if !calm { dip.speed += force } }

    // MARK: The record

    /// A new record comes flying, from a cover you chose or out of the frog's mouth.
    func put(_ new: Record, from p: CGPoint? = nil, side: Double = 20, isSquare: Bool = false) {
        if new.song.title != record?.song.title { titled = now }
        old = record?.ink ?? Style.inks[1]
        record = new
        isGone = false
        paint.jump(to: 0); paint.goal = 1
        flight = nil
        if let p, !calm { flight = (p, side, now, isSquare); needle.goal = 0 } else { paint.jump(to: 1) }
    }

    /// The cover came in later than the song.
    func dress(_ cover: CGImage?) { if let r = record { let f = flight, gone = isGone; put(Record(r.song, cover: cover)); flight = f; isGone = gone } }

    /// The frog has it on its tongue. The turntable is empty until the next one lands.
    func take() { isGone = true; flight = nil; needle.goal = 0 }
    var isEmpty: Bool { isGone }
    private var flying: Double { flight.map { clamp((now - $0.start) / 0.46) } ?? 1 }
    /// True from the moment it starts to fly until it has landed.
    var isLanding: Bool { flight != nil }
    var onLand: () -> Void = {}

    func rub(by turn: Double) { angle += turn }

    // MARK: Time

    /// True if it looks different from a moment ago.
    func step(_ dt: Double, _ box: Jukebox, pointer: CGPoint?, holding: Part?, note: (title: String, artist: String)?) -> Bool {
        now += dt
        guard isOpen || grown.value > 0.02 else { return false }
        x.step(dt); y.step(dt); grown.step(dt); dip.step(dt); paint.step(dt)
        let isTurning = box.isPlaying && holding != .record && !isLanding && !isGone
        spin.goal = isTurning ? 1 : 0
        if calm { spin.jump(to: 0) }
        spin.step(dt)
        angle += spin.value * dt * 2 * .pi * 0.5
        if let f = flight, now - f.start >= 0.46 { flight = nil; onLand(); knock(70) }
        // The arm comes down when the record is there, and goes up when the music stops.
        needle.goal = box.isPlaying && !isLanding && !isGone ? 0.35 + 0.65 * box.part : box.song != nil && record != nil && !isGone && !isLanding && box.position > 0.5 ? 0.25 : 0
        needle.step(dt)
        hovered = pointer.flatMap(part)
        pressed = holding

        let song = box.song
        let title = note?.title ?? song?.title.lowercased() ?? "play a song", artist = note?.artist ?? song?.artist.lowercased() ?? "click and type"
        let width = PixelFont.shared.width(title), extra = width - Deck.room, t = max(0, now - titled - 2)
        // A long title scrolls by, waits at both ends, and starts over.
        let trip = Double(max(1, extra)) / 22, cycle = trip + 4, at = t.truncatingRemainder(dividingBy: cycle)
        let shift = extra > 0 ? Int(clamp(at / trip) * Double(extra) * (at < trip + 2 ? 1 : 0)) : 0
        let ink = paint.value > 0.98 ? record?.ink ?? Style.inks[1] : Color.mix(old, record?.ink ?? Style.inks[1], (paint.value * 6).rounded() / 6)
        let new = Look(ink: ink, title: title, artist: artist, shift: shift, isPlaying: box.isPlaying, fill: Int((box.part * Double(Deck.room)).rounded()), volume: Int((box.volume / 100 * 29).rounded()), hovered: hovered, pressed: pressed,
                       time: song.map { _ in clock(holding == .bar || holding == .record || hovered == .bar ? box.position : -1, song?.seconds ?? 0) } ?? "")
        let hasNew = new != look
        if hasNew { look = new; draw(new) }
        return hasNew || spin.value > 0.01 || holding != nil || isLanding || !needle.isSettled || isMoving
    }

    var isMoving: Bool { ![x, y, grown, dip].allSatisfy { abs($0.value - $0.goal) < 0.01 && abs($0.speed) < 0.2 } || isLanding }

    private func clock(_ s: Double, _ all: Double) -> String { s < 0 ? "" : String(format: "%d:%02d / %d:%02d", Int(s) / 60, Int(s) % 60, Int(all) / 60, Int(all) % 60) }

    // MARK: Drawing

    /// The dark inks would disappear on a black screen.
    static func lively(_ ink: UInt32) -> UInt32 { [0x1B1D22: 0x4C5258, 0x173F2B: 0x24613A, 0x3B2A5E: 0x7B3F8C, 0x4A3226: 0x8A5A34][ink] ?? ink }

    private static let icons = (back: ["#....#", "#...##", "#..###", "#.####", "#..###", "#...##", "#....#"], next: ["#....#", "##...#", "###..#", "####.#", "###..#", "##...#", "#....#"],
                                play: ["#....", "###..", "####.", "#####", "####.", "###..", "#...."], pause: ["##.##", "##.##", "##.##", "##.##", "##.##", "##.##", "##.##"])

    private func draw(_ l: Look) {
        let c = l.ink, isLight = Color.isLight(c), strong = isLight ? Style.ink : Style.paper, soft = Color.mix(c, strong, 0.62), dark = Color.mix(c, Style.ink, isLight ? 0.18 : 0.34)
        body.clear()
        body.block(0..<Deck.wide, 0..<Deck.high, Color.mix(c, Style.ink, 0.3), step: 2)
        body.block(0..<Deck.wide, 0..<(Deck.high - 2), c, step: 2)
        body.oval(Deck.hub.x, Double(Deck.hub.y), 36, 36, dark)

        let font = PixelFont.shared, x0 = Deck.left, columns = x0..<(x0 + Deck.room)
        font.write(l.title, x0 - l.shift, 11, strong, on: &body, columns: columns)
        let small = l.time.isEmpty ? l.artist : l.time
        var artist = small
        while font.width(artist) > Deck.room, artist.count > 3 { artist = String(artist.dropLast(artist.hasSuffix("..") ? 3 : 1)) + ".." }
        font.write(artist, x0, 23, soft, on: &body)

        // The song, as a row of blocks.
        let isBar = l.hovered == .bar || l.pressed == .bar, top = isBar ? 39 : 40, bottom = isBar ? 45 : 44
        for x in 0..<Deck.room where x % 4 != 3 { for y in top..<bottom { body.set(x0 + x, y, x <= l.fill ? strong : dark) } }

        // A button moves up when you point at it, and down when you press it.
        func shift(_ p: Part) -> Int { l.pressed == p ? 1 : l.hovered == p ? -1 : 0 }
        body.stamp(Deck.icons.back, x0 + 2, 57 + shift(.back), strong)
        body.block((x0 + 15)..<(x0 + 34), (53 + shift(.play))..<(68 + shift(.play)), strong)
        body.stamp(l.isPlaying ? Deck.icons.pause : Deck.icons.play, x0 + (l.isPlaying ? 22 : 23), 57 + shift(.play), c)
        body.stamp(Deck.icons.next, x0 + 41, 57 + shift(.next), strong)
        for k in 0..<8 { let h = 2 + k, x = x0 + 63 + k * 4; for y in 0..<h { for d in 0..<2 { body.set(x + d, 64 - y, l.volume >= k * 4 + 1 ? strong : dark) } } }
    }

    /// The record: the cover in the middle of black vinyl. The light stays where it is while the record turns.
    private func drawDisc(_ r: Record, angle: Double, round: Double) {
        disc.clear()
        let half = Double(Deck.radius), cover = mix(half, 23, round), edge = mix(half * 1.5, half, round), c = cos(-angle), s = sin(-angle), k = Double(Record.side) / 2 / cover
        let ink = Color.bytes(Color.p3(0x0D0E12)), groove = Color.bytes(Color.p3(0x24262D)), shine = Color.bytes(Color.p3(0x4A4E59)), paper = Color.bytes(Color.p3(Style.paper))
        for y in -34..<34 { for x in -34..<34 {
            let px = Double(x) + 0.5, py = Double(y) + 0.5, far = hypot(px, py)
            guard far < edge, max(abs(px), abs(py)) < half else { continue }
            var color = ink
            if round < 1 ? max(abs(px), abs(py)) < cover && far < mix(half * 1.5, cover, round) : far < cover {
                let u = Int(((px * c - py * s) * k + Double(Record.side) / 2).rounded(.down)), v = Int(((px * s + py * c) * k + Double(Record.side) / 2).rounded(.down))
                color = r.dots[max(0, min(Record.side - 1, v)) * Record.side + max(0, min(Record.side - 1, u))]
                if round > 0.9 { if far < 1.6 { color = ink } else if far < 3 { color = paper } }
            } else {
                let isLit = abs(px * 0.5 - py) < far * 0.24
                color = Int(far) % 3 == 0 ? (isLit ? shine : groove) : isLit ? groove : ink
            }
            disc.set(x, y, bytes: color)
        } }
    }

    private func drawArm() {
        arm.clear()
        // From straight down, to the edge of the record, to its middle.
        let v = needle.value, a = v < 0.25 ? mix(-2, 14, max(0, v) / 0.25) : v < 0.35 ? mix(14, 22, (v - 0.25) / 0.1) : mix(22, 41, (v - 0.35) / 0.65), r = a * .pi / 180
        let way = (x: -sin(r), y: cos(r)), ink = look?.ink ?? Style.inks[1], metal = Color.isLight(ink) ? Style.ink : Style.paper
        for y in -5..<5 { for x in -5..<5 where hypot(Double(x) + 0.5, Double(y) + 0.5) < 5 { arm.set(Int(Deck.pivot.x) + x, Int(Deck.pivot.y) + y, hypot(Double(x) + 0.5, Double(y) + 0.5) < 2 ? ink : metal) } }
        for k in 0...Int(Deck.arm * 2) { let d = Double(k) / 2; for w in 0..<2 { arm.set(Int((Deck.pivot.x + way.x * d).rounded()) - w, Int((Deck.pivot.y + way.y * d).rounded()), metal) } }
        let end = (x: Int((Deck.pivot.x + way.x * Deck.arm).rounded()), y: Int((Deck.pivot.y + way.y * Deck.arm).rounded()))
        for y in -3..<3 { for x in -3..<2 { arm.set(end.x + x, end.y + y, Style.tongue) } }
    }

    func draw(_ pen: Renderer.Pen) {
        guard grown.value > 0.02 else { return }
        let f = frame, u = Deck.unit * grown.value, at = CGPoint(x: f.minX, y: f.minY)
        pen.canvas(body, id: 19, at: at, pixel: u)
        // Forty places in a turn, so it ticks round like an old game.
        let step = Double.pi / 20, turned = (angle / step).rounded() * step
        func disc(_ r: Record, _ p: CGPoint, _ pixel: Double, _ round: Double) { drawDisc(r, angle: turned, round: round); pen.canvas(self.disc, id: 17, at: p, pixel: pixel) }
        if let record, !isGone, flight == nil { disc(record, hub, u, 1) }
        drawArm()
        pen.canvas(arm, id: 16, at: at, pixel: u)
        if let record, let fl = flight {
            let k = flying, e = 1 - pow(1 - k, 2.2), h = hub, up = 120.0 * 4 * k * (1 - k) * (fl.isSquare ? 0.35 : 1)
            disc(record, CGPoint(x: mix(fl.from.x, h.x, e), y: mix(fl.from.y, h.y, e) - up), mix(fl.side / 68, u, e), fl.isSquare ? clamp((k - 0.35) / 0.5) : 1)
        } else if record == nil, !isGone {
            disc(Record(Song(title: "", artist: "")), hub, u, 1)
        }
    }

    /// The old record, on its way into the frog.
    func drawTaken(_ pen: Renderer.Pen, at p: CGPoint, size k: Double) { if let record { drawDisc(record, angle: angle, round: 1); pen.canvas(disc, id: 15, at: p, pixel: Deck.unit * k) } }
}
