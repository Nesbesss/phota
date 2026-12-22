import AVFoundation
import CoreGraphics
import Metal
import simd

/// The time line of an open video: moments from it on a row, like a strip of film. The frog hops over it while the video
/// plays, and you can pick the frog up and put it down somewhere else.
final class Strip {
    /// The size of a moment, and how sharp it is.
    private static let tile = 36.0, pixels = 72
    private let renderer: Renderer
    private var sheet: MTLTexture?, came: [Double] = [], twin: [Int: Int] = [:], loading: Task<Void, Never>?
    private var now = 0.0, opened = 0.0, closed: Double?
    private(set) var frame = CGRect.zero
    private var count: Int { came.count }
    /// The moment under the pointer comes closer.
    private var over: Int?, swell = Spring(0, response: 0.2, damping: 0.8)
    /// The one under the frog gives a little.
    private var stood = 0, dip = Spring(0, response: 0.2, damping: 0.5)
    /// Reduce Motion: it's simply there.
    var calm = false

    init(renderer: Renderer) { self.renderer = renderer }

    var isOpen: Bool { !came.isEmpty && closed == nil }
    private var isThere: Bool { !came.isEmpty && (closed.map { now - $0 < 0.25 } ?? true) }

    // MARK: Coming and going

    /// As wide as the video above it, if that's wide enough.
    func open(below video: CGRect, screen: CGSize) {
        place(below: video, screen: screen)
        came = Array(repeating: .infinity, count: Int((frame.width / Strip.tile).rounded()))
        twin = [:]
        opened = now; closed = nil; over = nil; stood = 0; swell.jump(to: 0)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: Strip.pixels * count, height: Strip.pixels, mipmapped: false)
        d.usage = .shaderRead; d.storageMode = .shared
        sheet = renderer.device.makeTexture(descriptor: d)
        loading?.cancel()
    }

    func place(below video: CGRect, screen: CGSize) {
        let n = isOpen ? Double(count) : (clamp(video.width, min(640, screen.width - 2 * Style.margin), screen.width - 2 * Style.margin) / Strip.tile).rounded(.down), wide = n * Strip.tile
        frame = CGRect(x: ((screen.width - wide) / 2).rounded(), y: screen.height - Style.strip, width: wide, height: Strip.tile)
    }

    func close() {
        guard isOpen else { return }
        loading?.cancel()
        closed = calm ? now - 1 : now
    }

    /// Fetches the moments, one after the other.
    func load(_ asset: AVAsset) {
        guard isOpen, let sheet else { return }
        let count = count
        loading = Task {
            guard let all = try? await asset.load(.duration), all.isNumeric, all.seconds > 0 else { return }
            let maker = AVAssetImageGenerator(asset: asset), side = Strip.pixels
            maker.appliesPreferredTrackTransform = true
            maker.maximumSize = CGSize(width: side * 2, height: side * 2)
            // The nearest frame that's quick to get will do.
            let slack = CMTime(seconds: all.seconds / Double(count) / 2, preferredTimescale: 600)
            maker.requestedTimeToleranceBefore = slack; maker.requestedTimeToleranceAfter = slack
            for await shot in maker.images(for: (0..<count).map { CMTime(seconds: (Double($0) + 0.5) / Double(count) * all.seconds, preferredTimescale: 600) }) {
                guard !Task.isCancelled else { return maker.cancelAllCGImageGeneration() }
                guard let image = try? shot.image else { continue }
                let n = min(count - 1, Int(shot.requestedTime.seconds / all.seconds * Double(count))), dots = await Strip.square(Sent(value: image), side)
                guard !Task.isCancelled, self.sheet === sheet else { return }
                dots.withUnsafeBytes { sheet.replace(region: MTLRegionMake2D(n * side, 0, side, side), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: side * 4) }
                came[n] = now
            }
            // Very short videos don't have a moment for every place. Those borrow the one next to it.
            let there = came.indices.filter { came[$0] < .infinity }
            guard !there.isEmpty else { return }
            for n in came.indices where came[n] == .infinity { twin[n] = there.min { abs($0 - n) < abs($1 - n) }; came[n] = now }
        }
    }

    @concurrent private static func square(_ image: Sent<CGImage>, _ side: Int) async -> [SIMD4<UInt8>] {
        let w = image.value.width, h = image.value.height, s = min(w, h)
        let middle = image.value.cropping(to: CGRect(x: (w - s) / 2, y: (h - s) / 2, width: s, height: s)) ?? image.value
        return Decode.pixels(middle, width: side, height: side)
    }

    // MARK: Places

    /// The part of the video at a point, from 0 to 1.
    func part(at x: Double) -> Double { clamp((x - frame.minX) / frame.width) }
    func contains(_ p: CGPoint) -> Bool { isOpen && frame.insetBy(dx: -10, dy: -10).contains(p) }
    private func tile(at part: Double) -> Int { max(0, min(count - 1, Int(part * Double(count)))) }

    /// Where the frog stands on a moment.
    private func spot(_ n: Int) -> CGPoint { CGPoint(x: frame.minX + (Double(n) + 0.5) * Strip.tile, y: frame.minY + 2 + (n == stood ? dip.value : 0)) }
    func spot(at part: Double) -> CGPoint { spot(tile(at: part)) }

    /// Where the frog is while the video plays. It hops to the next moment just in time, and in a short video it takes a few
    /// at once. `leap` says how far it is in its hop, and `rest` how long it has been sitting.
    func walk(_ time: (now: Double, all: Double)) -> (at: CGPoint, leap: Double, rest: Double) {
        let each = time.all / Double(count), stride = max(1, Int((0.44 / each).rounded(.up))), stay = each * Double(stride)
        let stop = Int(clamp(time.now, 0, time.all - 0.001) / stay), a = min(count - 1, stop * stride), b = min(count - 1, a + stride)
        let rest = time.now - Double(stop) * stay, leap = b > a && (stop + 1) * stride < count ? clamp((rest - (stay - 0.26)) / 0.26) : 0
        if a != stood, leap == 0 { stood = a; if !calm { dip.speed += 90 } }
        let from = spot(a), to = spot(b), high = 9 + 0.1 * (to.x - from.x)
        return (CGPoint(x: mix(from.x, to.x, leap), y: mix(from.y, to.y, leap) - high * 4 * leap * (1 - leap)), leap, rest)
    }

    // MARK: Time

    /// True if something moved.
    func step(_ dt: Double, pointer: CGPoint?) -> Bool {
        now += dt
        guard isThere else { return false }
        let new = pointer.flatMap { contains($0) ? tile(at: part(at: $0.x)) : nil }
        swell.goal = new == nil ? 0 : 1
        if let new { over = new }
        swell.step(dt); dip.step(dt)
        return !swell.isSettled || !dip.isSettled || now - opened < 0.8 || closed != nil || came.contains { now - $0 < 0.4 } || new != nil
    }

    // MARK: Drawing

    /// What has been played is bright, the rest is still in the dark.
    func draw(_ pen: Renderer.Pen, _ pictures: Pictures, part: Double) {
        guard isThere, let sheet else { return }
        func where_(_ n: Int) -> (x: Double, y: Double, side: Double) {
            let rise = calm ? 1 : seg(now, opened + 0.12 + Double(n) * 0.008, opened + 0.5 + Double(n) * 0.008), fall = closed.map { seg(now, $0, $0 + 0.2, .easeIn) } ?? 0
            let grown = n == over ? swell.value : 0, side = (Strip.tile - 2) * (1 + 0.9 * grown)
            return (frame.minX + (Double(n) + 0.5) * Strip.tile, frame.maxY - 1 - side / 2 + (n == stood ? dip.value : 0) + (1 - rise + fall) * (Style.strip + 10), side)
        }
        let here = tile(at: part), order = (0..<count).filter { $0 != over } + (over.map { [$0] } ?? [])
        for n in order {
            let w = where_(n), light: Float = n <= here || (n == over && swell.value > 0.3) ? 1 : 0.42, age = now - came[n]
            if age < 0 {
                pen.quads(pictures) { $0[0] = Quad(x: Float(w.x), y: Float(w.y), width: Float(w.side), height: Float(w.side), color: Color.packed(Style.ink), corner: Float(Style.step(w.side))); return 1 }
                continue
            }
            let inset = 0.5 / Float(Strip.pixels), wide = 1 / Float(count), step = Int(age / 0.06)
            pen.photo(Photo(center: SIMD2(Float(w.x), Float(w.y)), size: SIMD2(repeating: Float(w.side)), crop: SIMD4((Float(twin[n] ?? n) + inset) * wide, inset, wide * (1 - 2 * inset), 1 - 2 * inset),
                            blocks: step > 2 || calm ? 0 : 3 * exp2(Float(step)), corner: Float(Style.step(w.side)), light: light), sheet)
        }
    }
}
