import CoreGraphics
import Foundation
import ImageIO

/// What's behind everything in Phota's own window. It's painted once in big pixels, and only the stars and the snow move.
/// All of it is a bit dark, so the photos and the words stay in front.
final class Backdrop {
    static let unit = 6.0

    var calm = false
    private var size = CGSize.zero, now = 0.0, beat = 0, checked = -9.0
    private var canvas = Canvas(width: 1, height: 1)
    private var painted: Key?, scene = Looks.Scene.plain
    private struct Key: Equatable { var looks: Looks.Scene, photo: Int, wide: Int, high: Int, hour: Int }

    func resize(_ size: CGSize) { self.size = size; checked = -9 }

    /// True if there's something new to see.
    func step(_ dt: Double) -> Bool {
        now += dt
        let looks = Looks.now
        var isNew = false
        if looks.scene != scene || looks.photo != painted?.photo || now - checked > 20 {
            checked = now
            // Only the time of day looks different at another time.
            let key = Key(looks: looks.scene, photo: looks.photo, wide: Int((size.width / Backdrop.unit).rounded(.up)), high: Int((size.height / Backdrop.unit).rounded(.up)), hour: looks.scene == .day ? Int(Backdrop.hour * 4) : 0)
            if key != painted { painted = key; scene = looks.scene; paint(key); isNew = true }
        }
        guard hasSnow || hasStars, !calm else { return isNew }
        let b = Int(now * (hasSnow ? 10 : 3))
        defer { beat = b }
        return isNew || b != beat
    }

    private static var hour: Double {
        #if DEBUG
        if let h = UserDefaults.standard.string(forKey: "hour").flatMap(Double.init) { return h }
        #endif
        let c = Calendar.current.dateComponents([.hour, .minute], from: .now)
        return Double(c.hour ?? 12) + Double(c.minute ?? 0) / 60
    }
    private var isNight: Bool { let h = Double(painted?.hour ?? 48) / 4; return h < 6 || h >= 21 }
    private var hasSnow: Bool { scene == .snow }
    private var hasStars: Bool { [.pond, .space, .sunset].contains(scene) || scene == .day && isNight }

    // MARK: Painting

    private static let grain: [Double] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5].map { ($0 + 0.5) / 16 }
    private var w: Int { canvas.width }
    private var h: Int { canvas.height }

    private func paint(_ key: Key) {
        canvas = Canvas(width: max(1, key.wide), height: max(1, key.high))
        switch key.looks {
        case .plain: break
        case .sunset: sunset()
        case .pond: pond()
        case .snow: snow()
        case .space: space()
        case .day: day(Double(key.hour) / 4)
        case .photo: photo()
        }
    }

    /// Colours from top to bottom. They run into each other with a dither, as on an old screen.
    private func sky(_ bands: [UInt32], _ rows: Range<Int>) {
        for y in rows where y < h { for x in 0..<w {
            let k = Double(y - rows.lowerBound) / Double(max(1, rows.count)) * Double(bands.count - 1)
            canvas.set(x, y, bands[min(bands.count - 1, Int(k + Backdrop.grain[(y & 3) * 4 + (x & 3)]))])
        } }
    }

    /// A row of hills, with some light on their tops.
    private func hills(_ base: Int, _ high: Double, _ wide: Double, _ seed: Double, _ color: UInt32, top: UInt32) {
        for x in 0..<w {
            let s = Double(x) / wide + seed, y = base - Int(high * (0.6 * sin(s) + 0.4 * sin(s * 2.3 + seed)))
            for v in max(0, y)..<max(y, h, 0) { canvas.set(x, v, v < y + 2 ? top : color) }
        }
    }

    private func crescent(_ cx: Int, _ cy: Int, _ r: Double, _ color: UInt32) {
        for v in -9...9 { for u in -9...9 {
            let x = Double(u) + 0.5, y = Double(v) + 0.5
            if hypot(x, y) < r, hypot(x - r * 0.5, y + r * 0.35) > r * 0.85 { canvas.set(cx + u, cy + v, color) }
        } }
    }

    private func sunset() {
        let sea = h * 68 / 100
        sky([0x120C24, 0x21143C, 0x3C2153, 0x642B5E, 0x8A3650, 0xA54A34], 0..<sea)
        // The sun is half in the sea, with stripes, as on an old arcade machine.
        let cx = w / 2, r = Double(h) * 0.2
        for y in max(0, sea - Int(r))..<sea {
            let d = Double(sea - y), half = Int((r * r - d * d).squareRoot())
            if d < r * 0.6, Int(d) % 5 < 1 + Int((0.6 - d / r) * 3) { continue }
            for x in -half..<half { canvas.set(cx + x, y, d > r * 0.55 ? 0xD9A03C : d > r * 0.25 ? 0xCF7430 : 0xC04E3C) }
        }
        sky([0x3A1E48, 0x24163A, 0x150E26], sea..<h)
        for n in 0..<60 {
            let y = sea + 1 + Int(seeded(n, 31) * Double(h - sea)), far = Double(y - sea) / Double(h - sea), x = cx + Int((seeded(n, 32) - 0.5) * r * (1.6 + far * 2)), long = 3 + Int(seeded(n, 33) * 8)
            for k in 0..<long { canvas.set(x + k - long / 2, y, far < 0.4 ? 0xA54A34 : 0x642B5E) }
        }
    }

    private func pond() {
        let water = h * 74 / 100
        sky([0x060912, 0x0A1220, 0x0D1E2E, 0x12303C], 0..<water)
        crescent(w * 84 / 100, h * 15 / 100, 8, 0xE9DDBB)
        hills(water - 2, 5, 19, 1.3, 0x0A1B22, top: 0x0F2830)
        sky([0x155F62, 0x104C51, 0x0C3A41, 0x092A31], water..<h)
        for x in 0..<w { canvas.set(x, water, (x / 3) % 4 == 0 ? 0x7FE0C4 : 0x2E9A8E) }
        for n in 0..<46 { let y = water + 2 + Int(seeded(n, 41) * Double(h - water)), x = Int(seeded(n, 42) * Double(w)); for k in 0..<3 + n % 6 { canvas.set(x + k, y, 0x1F7B79) } }
        // The moon, broken into stripes.
        for y in stride(from: water + 2, to: h - 3, by: 2) { let half = 2 + Int(seeded(y, 43) * 4); for x in -half..<half { canvas.set(w * 84 / 100 + x, y, 0x7FA99B) } }
        // Lily pads, never in the middle: the frog sits there.
        for n in 0..<8 {
            let side = n % 2 == 0 ? seeded(n, 44) * 0.34 : 0.66 + seeded(n, 44) * 0.34, x = Int(side * Double(w)), y = Double(water) + 5 + seeded(n, 45) * Double(max(1, h - water - 10)), a = 6 + seeded(n, 46) * 5
            canvas.oval(x, y + 1, a, 2.4, 0x0A2E34); canvas.oval(x, y, a, 2.2, 0x24613A); canvas.oval(x, y - 0.4, a - 1.5, 1.4, 0x2E8540)
            if n % 3 == 0 { canvas.stamp([".#.", "###"], x - 1, Int(y) - 3, 0xD94F9B); canvas.set(x, Int(y) - 2, 0xFFD3E2) }
        }
        // Reeds on both sides.
        for n in 0..<16 {
            let x = n % 2 == 0 ? Int(seeded(n, 47) * 26) : w - 1 - Int(seeded(n, 47) * 26), high = 16 + Int(seeded(n, 48) * 22), foot = water + 4 + n % 4
            for y in 0..<high { canvas.set(x + (y > high * 2 / 3 ? (n % 4 < 2 ? 1 : -1) : 0), foot - y, 0x173F2B) }
            if n % 3 == 0 { for y in 0..<6 { for u in 0..<2 { canvas.set(x + u + (n % 4 < 2 ? 1 : -1), foot - high - y + 2, 0x4A3226) } } }
        }
    }

    private func snow() {
        sky([0x0A1020, 0x101B33, 0x1A2B4A, 0x2A4166], 0..<h)
        hills(h * 66 / 100, 9, 34, 0.4, 0x2F4666, top: 0x49658A)
        func tree(_ x: Int, _ foot: Int, _ high: Int) {
            for y in 0..<high { let half = 1 + (high - y) * 2 / 5 - (high - y) % 4 / 2; for u in -max(0, half)..<max(1, half) { canvas.set(x + u, foot - y, (high - y) % 4 == 1 ? 0x8FA9C2 : 0x12302B) } }
            for y in 0..<3 { for u in -1..<1 { canvas.set(x + u, foot + y, 0x2E2018) } }
        }
        for n in 0..<22 { tree(Int(seeded(n, 51) * Double(w)), h * 72 / 100 + Int(seeded(n, 52) * 6), 9 + Int(seeded(n, 53) * 9)) }
        hills(h * 78 / 100, 5, 27, 2.1, 0x56718F, top: 0x8FA9C2)
        for n in 0..<7 { let side = n % 2 == 0 ? seeded(n, 54) * 0.3 : 0.7 + seeded(n, 54) * 0.3; tree(Int(side * Double(w)), h * 86 / 100 + n, 20 + Int(seeded(n, 55) * 14)) }
        hills(h * 92 / 100, 3, 40, 0.9, 0x6E8AA6, top: 0xA9BFD2)
    }

    private func space() {
        for y in 0..<h { for x in 0..<w {
            // A cloud of gas from corner to corner.
            let u = Double(x) / Double(w), v = Double(y) / Double(h), off = abs(v - 0.85 + u * 0.75 + 0.06 * sin(u * 11) + 0.04 * sin(u * 23 + v * 9))
            let k = max(0, 1 - off / 0.34) * (0.7 + 0.3 * sin(u * 17 + v * 13)) * 3.2
            canvas.set(x, y, [0x07070F, 0x130F26, 0x24183F, 0x3B2458][min(3, Int(k + Backdrop.grain[(y & 3) * 4 + (x & 3)] * 0.9))])
        } }
        // A planet with a ring. The ring goes behind it, and comes back in front.
        let cx = w * 82 / 100, cy = h * 24 / 100, r = 13.0
        func ring(_ isFront: Bool) {
            for v in -9...9 { for u in -26...26 {
                let x = Double(u) + 0.5, y = Double(v) + 0.5 + x * 0.18, d = hypot(x / 24, y / 5)
                if d < 1, d > 0.76, (y > 0) == isFront { canvas.set(cx + u, cy + v, d > 0.9 ? 0x8A6A4A : 0xC79A5E) }
            } }
        }
        ring(false)
        for v in -14...14 { for u in -14...14 {
            let x = Double(u) + 0.5, y = Double(v) + 0.5
            guard hypot(x, y) < r else { continue }
            let light = (-x - y) / r * 0.8 + Backdrop.grain[(v & 3) * 4 + (u & 3)] * 0.5 + (Int(y + 20) % 7 < 2 ? 0.15 : 0)
            canvas.set(cx + u, cy + v, light > 0.75 ? 0xE08A5A : light > 0.05 ? 0xB3553E : 0x6B2F3C)
        } }
        ring(true)
        canvas.oval(w * 14 / 100, Double(h) * 0.62, 5, 5, 0x4C5258); canvas.oval(w * 14 / 100 - 1, Double(h) * 0.62 - 1, 3.4, 3.4, 0x8F9396)
    }

    /// The same hills all day, in the light of right now.
    private func day(_ hour: Double) {
        let land = h * 76 / 100, isDim = hour < 6 || hour >= 21
        let (air, far, near): ([UInt32], (UInt32, UInt32), (UInt32, UInt32)) = switch hour {
        case 6..<9: ([0x2A2F5C, 0x5A4A7A, 0x9A5F78, 0xC98563], (0x33445A, 0x4F5E70), (0x1E4034, 0x2F5C42))
        case 9..<17: ([0x24587F, 0x32719A, 0x4A8DB0, 0x74AABD], (0x2B6353, 0x3C7C62), (0x24613A, 0x37803F))
        case 17..<21: ([0x1B1740, 0x43265E, 0x85375A, 0xB9603C], (0x2D2447, 0x463158), (0x17302C, 0x274A36))
        default: ([0x060912, 0x0A1020, 0x101B33, 0x1A2B4A], (0x0F1C2E, 0x182A40), (0x0B1D1A, 0x143028))
        }
        sky(air, 0..<h)
        // The sun comes up on the left and goes down on the right. At night the moon does.
        let way = isDim ? (hour < 6 ? hour + 3 : hour - 21) / 9 : (hour - 6) / 15, x = Int((0.08 + 0.84 * way) * Double(w)), y = land - 8 - Int(sin(way * .pi) * Double(h) * 0.58)
        if isDim { crescent(x, y, 8, 0xE9DDBB) } else {
            canvas.oval(x, Double(y), 9, 9, 0xD9A03C); canvas.oval(x, Double(y), 7, 7, 0xF0CC78)
            for n in 0..<6 {
                let cx = Int(seeded(n, 61) * Double(w)), cy = Double(h) * (0.1 + 0.4 * seeded(n, 62)), a = 8 + seeded(n, 63) * 9, c = Color.mix(air[min(3, 1 + n % 3)], 0xFFF7E0, 0.35)
                canvas.oval(cx, cy, a, 2.6, c); canvas.oval(cx - 3, cy - 2, a * 0.5, 2.8, c); canvas.oval(cx + 4, cy - 1.4, a * 0.4, 2.2, c)
            }
        }
        hills(land, 9, 31, 0.7, far.0, top: far.1)
        hills(h * 87 / 100, 5, 24, 2.6, near.0, top: near.1)
    }

    /// Your own photo, in few colours and big pixels.
    private func photo() {
        guard let source = CGImageSourceCreateWithURL(Looks.copy as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: Color.space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        let k = max(Double(w) / Double(image.width), Double(h) / Double(image.height)), size = CGSize(width: Double(image.width) * k, height: Double(image.height) * k)
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: (Double(w) - size.width) / 2, y: (Double(h) - size.height) / 2, width: size.width, height: size.height))
        guard let bytes = c.data?.assumingMemoryBound(to: UInt8.self) else { return }
        let steps = 14.0
        for y in 0..<h { for x in 0..<w {
            let i = (y * w + x) * 4, g = Backdrop.grain[(y & 3) * 4 + (x & 3)]
            func part(_ n: Int) -> UInt8 { UInt8(min(steps, (Double(bytes[i + n]) / 255 * steps + g).rounded(.down)) / steps * 255 * 0.58) }
            canvas.set(x, y, bytes: SIMD4(part(0), part(1), part(2), 255))
        } }
    }

    // MARK: Drawing

    private static let bright = Color.packed(0xBFE9F5), soft = Color.packed(0x8F9396), faint = Color.packed(0x4C5258), flake = Color.packed(0xD6E4EE), small = Color.packed(0x8FA9C2)

    func draw(_ pen: Renderer.Pen, _ pictures: Pictures) {
        guard scene != .plain, painted != nil else { return }
        pen.canvas(canvas, id: 990, at: .zero, pixel: Backdrop.unit)
        if hasStars { stars(pen, pictures) }
        if hasSnow { flakes(pen, pictures) }
    }

    private func stars(_ pen: Renderer.Pen, _ pictures: Pictures) {
        let many = scene == .space ? 150 : scene == .sunset ? 34 : 70, deep = scene == .space ? 1.0 : scene == .sunset ? 0.3 : 0.58, t = calm ? 0 : beat
        pen.quads(pictures) { out in
            var n = 0
            for i in 0..<many {
                let k = (t + Int(seeded(i, 72) * 60)) % 14, isBig = i % 9 == 0, s = isBig ? Backdrop.unit : Backdrop.unit / 2
                if !calm, k == 0, i % 2 == 0 { continue }
                let x = (seeded(i, 73) * size.width / 6).rounded() * 6, y = (seeded(i, 74) * size.height * deep / 6).rounded() * 6
                out[n] = Quad(x: Float(x), y: Float(y), width: Float(s), height: Float(s), color: isBig ? Backdrop.bright : k < 4 ? Backdrop.soft : Backdrop.faint); n += 1
            }
            return n
        }
    }

    private func flakes(_ pen: Renderer.Pen, _ pictures: Pictures) {
        let t = calm ? 0 : Double(beat) / 10
        pen.quads(pictures) { out in
            for i in 0..<130 {
                let isNear = i % 3 == 0, s = isNear ? 6.0 : 3.0, fall = (isNear ? 58.0 : 30) + 18 * seeded(i, 81)
                let y = (seeded(i, 82) * (size.height + 20) + t * fall).truncatingRemainder(dividingBy: size.height + 20) - 10
                let x = (seeded(i, 83) * size.width + 14 * sin(t * 0.7 + Double(i)) + size.width).truncatingRemainder(dividingBy: size.width)
                out[i] = Quad(x: Float((x / 3).rounded() * 3), y: Float((y / 3).rounded() * 3), width: Float(s), height: Float(s), color: isNear ? Backdrop.flake : Backdrop.small)
            }
            return 130
        }
    }
}
