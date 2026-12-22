import CoreGraphics
import Foundation
import Metal
import simd

/// The songs that were found, as a row of covers. The frog spits them out, and you choose one.
final class Songs {
    struct Cover {
        let song: Song
        fileprivate(set) var image: CGImage?
        fileprivate var texture: MTLTexture?, came = Double.infinity, start = 0.0
        fileprivate var x = Spring(0, response: 0.5, damping: 0.74), y = Spring(0, response: 0.5, damping: 0.74), side = Spring(0, response: 0.42, damping: 0.76), dip = Spring(0, response: 0.24, damping: 0.4)
    }

    private static let gap = 26.0
    private let renderer: Renderer
    private(set) var covers: [Cover] = []
    private(set) var selected: Int?
    private(set) var isOpen = false
    private var now = 0.0, screen = CGSize.zero, middle = 0.0, turn = 0
    var calm = false

    init(renderer: Renderer) { self.renderer = renderer }

    func resize(_ size: CGSize, middle: Double) { screen = size; self.middle = middle; for n in covers.indices { aim(n) } }

    // MARK: Places

    private var side: Double { let n = Double(max(1, covers.count)); return min(210, (screen.width - 2 * Style.margin - 24 - (n - 1) * Songs.gap) / n, screen.height * 0.3).rounded(.down) }
    private func place(_ n: Int) -> CGPoint { CGPoint(x: (screen.width / 2 + (Double(n) - Double(covers.count - 1) / 2) * (side + Songs.gap)).rounded(), y: middle.rounded()) }
    func frame(_ n: Int) -> CGRect { let c = covers[n], s = c.side.value; return CGRect(x: c.x.value - s / 2, y: c.y.value + c.dip.value - s / 2, width: s, height: s) }
    func seat(_ n: Int) -> CGPoint { let f = frame(n); return CGPoint(x: f.midX, y: f.minY + 4) }
    func restingSeat(_ n: Int) -> CGPoint { CGPoint(x: covers[n].x.goal, y: covers[n].y.goal - covers[n].side.goal / 2 + 4) }
    func cover(at p: CGPoint) -> Int? {
        guard isOpen else { return nil }
        return covers.indices.first { n in let c = place(n); return abs(p.x - c.x) < (side + Songs.gap) / 2 && p.y > c.y - side / 2 - 12 && p.y < c.y + side / 2 + 62 }
    }

    private func aim(_ n: Int) {
        let p = place(n), isChosen = selected == n
        covers[n].x.goal = p.x; covers[n].y.goal = p.y - (isChosen ? 6 : 0)
        covers[n].side.goal = isOpen ? (side * (isChosen ? 1.08 : selected == nil ? 1 : 0.95)).rounded() : 0
        if calm { for k in [\Cover.x, \.y, \.side] { covers[n][keyPath: k].jump(to: covers[n][keyPath: k].goal) } }
    }

    // MARK: Coming and going

    func open(_ songs: [Song], from mouth: CGPoint) {
        turn += 1
        isOpen = true; selected = nil
        covers = songs.map { Cover(song: $0) }
        for n in covers.indices {
            covers[n].start = now + (calm ? 0 : 0.12 + 0.06 * Double(n))
            covers[n].x.jump(to: mouth.x); covers[n].y.jump(to: mouth.y); covers[n].side.jump(to: 0)
            covers[n].y.speed = -screen.height * 0.9
            aim(n)
            let mine = turn
            guard let url = covers[n].song.cover else { continue }
            Task {
                guard let image = await SongSearch.cover(url)?.value, mine == turn else { return }
                covers[n].image = image
                covers[n].texture = renderer.texture(Decode.pixels(image, width: image.width, height: image.height), width: image.width, height: image.height)
                covers[n].came = max(now, covers[n].start + 0.15)
            }
        }
    }

    /// `chosen` is gone at once: it flies on as a record.
    func close(chosen: Int? = nil) {
        isOpen = false; selected = nil; turn += 1
        for n in covers.indices {
            covers[n].side.response = 0.18; covers[n].side.damping = 1; covers[n].side.goal = 0
            if n == chosen || calm { covers[n].side.jump(to: 0) }
        }
    }

    func select(_ n: Int?) {
        guard isOpen, n != selected else { return }
        selected = n
        for k in covers.indices { covers[k].x.response = 0.3; covers[k].y.response = 0.3; covers[k].side.response = 0.3; aim(k) }
    }

    func knock(_ n: Int) { if !calm { covers[n].dip.speed += 130 } }

    // MARK: Time

    /// True if something changed.
    func step(_ dt: Double) -> Bool {
        now += dt
        var isMoving = false
        for n in covers.indices {
            guard now >= covers[n].start else { isMoving = true; continue }
            for k in [\Cover.x, \.y, \.side, \.dip] {
                covers[n][keyPath: k].step(dt)
                let s = covers[n][keyPath: k]
                if abs(s.value - s.goal) > 0.05 || abs(s.speed) > 0.5 { isMoving = true }
            }
            if now - covers[n].came < 0.6 { isMoving = true }
        }
        if !isOpen, !isMoving { covers = [] }
        return isMoving
    }

    // MARK: Drawing

    func draw(_ pen: Renderer.Pen, _ pictures: Pictures) {
        for (n, c) in covers.enumerated() where c.side.value > 1 && now >= c.start {
            let f = frame(n), light: Float = selected == nil || selected == n ? 1 : 0.62, age = now - c.came
            if let t = c.texture, age >= 0 {
                let step = Int(age / 0.07)
                pen.photo(Photo(center: SIMD2(Float(f.midX), Float(f.midY)), size: SIMD2(Float(f.width), Float(f.height)), blocks: step > 5 || calm ? 0 : 3 * exp2(Float(step)), corner: Float(Style.step(f.width)), light: light), t)
            } else {
                pen.quads(pictures) { $0[0] = Quad(x: Float(f.midX), y: Float(f.midY), width: Float(f.width), height: Float(f.height), color: Color.packed(Style.sunset[n % 8]), corner: Float(Style.step(f.width)), light: light); return 1 }
            }
            guard isOpen else { continue }
            let font = PixelFont.shared, shown = clamp((now - c.start - 0.3) / 0.25), isChosen = selected == n
            guard shown > 0 else { continue }
            var canvas = Canvas(width: 130, height: 26, originX: 65)
            let most = Int(side / Style.perch.text) + 8
            func short(_ s: String) -> String { var s = s.lowercased(); while font.width(s) > most, s.count > 3 { s = String(s.dropLast(s.hasSuffix("..") ? 3 : 1)) + ".." }; return s }
            let title = short(c.song.title), artist = short(c.song.artist)
            font.write(String(title.prefix(Int((shown * Double(title.count)).rounded(.up)))), -font.width(title) / 2, 1, selected == nil || isChosen ? Style.paper : 0x9B937C, on: &canvas)
            if shown == 1 { font.write(artist, -font.width(artist) / 2, 14, isChosen ? Style.inks[1] : Looks.now.scene == .plain ? 0x7A7058 : 0xD8C9A6, on: &canvas) }
            if Looks.now.scene != .plain { canvas.addEdge(Style.ink) }
            pen.canvas(canvas, id: 30 + n, at: CGPoint(x: c.x.value.rounded(), y: (c.y.value + c.side.value / 2 + 16).rounded()), pixel: Style.perch.text)
        }
    }
}

/// Notes that float up while there's music.
final class Notes {
    private struct Bit { var at: CGPoint, start: Double, seed: Int, color: UInt32 }
    private static let shapes = [["..##.", "..#.#", "..#..", "..#..", "###..", "###.."], ["..######", "..#....#", "..#....#", "..#....#", "###..###", "###..###"]]
        .map { rows in rows.enumerated().flatMap { y, row in row.utf8.enumerated().filter { $1 == 35 }.map { (x: Double($0.offset) - 3, y: Double(y) - 3) } } }
    private static let life = 1.7, dot = 3.0
    private var bits: [Bit] = [], now = 0.0, count = 0

    var isBusy: Bool { !bits.isEmpty }

    func add(at p: CGPoint, _ color: UInt32) {
        count += 1
        if bits.count < 24 { bits.append(Bit(at: p, start: now, seed: count, color: color)) }
    }

    func step(_ dt: Double) { now += dt; bits.removeAll { now - $0.start > Notes.life } }

    func write(to out: UnsafeMutablePointer<Quad>) -> Int {
        var n = 0
        for b in bits {
            let t = (now - b.start) / Notes.life, side = b.seed % 2 == 0 ? 1.0 : -1.0, d = Notes.dot
            // It comes up fast, sways, and flickers before it's gone.
            if t > 0.8, Int(t * 60) % 2 == 0 { continue }
            let x = b.at.x + side * (14 + 34 * seeded(b.seed, 1)) * seg(t, 0, 0.5) + 7 * sin(t * 9 + Double(b.seed)), y = b.at.y - (70 + 60 * seeded(b.seed, 2)) * seg(t, 0, 1, .easeOut)
            for p in Notes.shapes[b.seed / 2 % 2] {
                out[n] = Quad(x: Float(((x / d).rounded() + p.x + 0.5) * d), y: Float(((y / d).rounded() + p.y + 0.5) * d), width: Float(d), height: Float(d), color: Color.packed(b.color))
                n += 1
            }
        }
        return n
    }
}
