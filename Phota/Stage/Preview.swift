import AVFoundation
import CoreGraphics
import ImageIO
import Metal
import simd

/// One photo, as big as it goes. It grows out of its tile, starts as big pixels and gets sharp,
/// while its own colour takes over the screen.
final class Preview {
    /// A picture on the screen: the open one, or one that's on its way out.
    private struct Shot {
        let item: Int
        var x, y, w, h: Spring
        var age = 0.0
        var sharpSince: Double?
        var isLeaving = false, isGoingHome = false
        /// If it's a video. It keeps its last frame until it's gone. And whether it was already running in its tile.
        var movie: Movie?, isRunning = false
    }

    private struct Layer { var color: UInt32; var origin: CGPoint; var radius: Double; var speed: Double }

    private let renderer: Renderer
    private let photos: PhotosLibrary
    private var shots: [Shot] = [], layers: [Layer] = []
    /// Full pictures, the last used at the end.
    private var full: [(item: Int, texture: MTLTexture)] = []
    private var loading: Set<Int> = []
    private var movie: Movie?
    let strip: Strip
    /// Whether videos are quiet. Remembered for next time.
    var isMuted = Kept.store.bool(forKey: "muted") { didSet { Kept.store.set(isMuted, forKey: "muted"); movie?.isMuted = isMuted } }
    /// Goes up when another picture opens, so the frames of the last one stop coming.
    private var flipbook = 0
    /// The same photo, but in pixels, and since when.
    private var print: (item: Int, texture: MTLTexture)?, printed = 0.0, clock = 0.0
    var isDeveloping: Bool { clock - printed < 0.5 }
    /// It falls apart into blocks, and what's left are the pixels. Nil puts the photo back.
    func develop(_ t: MTLTexture?) { print = item.flatMap { i in t.map { (i, $0) } }; printed = clock; isTurned = true }

    /// Something new to show that isn't moving.
    private var isTurned = false
    private var screen = CGSize.zero, scale = 2.0
    private var zoom = Spring(1, response: 0.3), panX = Spring(0, response: 0.25), panY = Spring(0, response: 0.25)

    /// The item that is open.
    private(set) var item: Int?
    /// The tile that has to stay empty on the wall, until its photo is back.
    var away: Int? { shots.last { !$0.isLeaving || $0.isGoingHome }?.item }
    var isBusy: Bool { !shots.isEmpty || !layers.isEmpty }
    /// The whole screen is one colour, so there's no need to draw the wall.
    var coversWall: Bool { layers.contains { $0.radius > hypot(screen.width, screen.height) + 200 } }
    var isZoomed: Bool { zoom.goal > 1.01 }
    /// Reduce Motion: photos and colours change on the spot.
    var calm = false { didSet { strip.calm = calm } }

    var items: () -> [Item] = { [] }
    var ink: (Int) -> Int = { _ in 0 }
    var aspect: (Int) -> Float = { _ in 1 }

    init(renderer: Renderer, photos: PhotosLibrary) { self.renderer = renderer; self.photos = photos; strip = Strip(renderer: renderer) }

    func resize(_ size: CGSize, _ scale: Double) {
        screen = size; self.scale = scale
        if let i = shots.indices.last, !shots[i].isLeaving { aim(i, at: fit(shots[i].item)); if strip.isOpen { strip.place(below: fit(shots[i].item), screen: size) } }
    }

    /// As big as fits above the frog, but never more than one point per pixel.
    private func fit(_ i: Int) -> CGRect {
        let shape = Double(aspect(i)), item = items()[i]
        // Below a video there's its time line, with the frog on top.
        let room = CGRect(x: Style.margin, y: Style.margin, width: screen.width - 2 * Style.margin, height: screen.height - Style.margin - (item.isVideo ? Style.strip + 58 : Style.below))
        var w = min(room.width, room.height * shape)
        if item.width > 0, !item.isVideo { w = min(w, max(Double(max(item.width, item.height)), 320) * min(1, shape)) }
        let h = w / shape
        return CGRect(x: (room.midX - w / 2).rounded(), y: (room.midY - h / 2).rounded(), width: w.rounded(), height: h.rounded())
    }

    private func aim(_ n: Int, at r: CGRect) { shots[n].x.goal = r.midX; shots[n].y.goal = r.midY; shots[n].w.goal = r.width; shots[n].h.goal = r.height }

    private func spring(_ v: Double, _ response: Double = 0.44, _ damping: Double = 0.8) -> Spring { Spring(v, response: response, damping: damping) }

    // MARK: Open, next, close

    /// `playing` is the video, if it's already running in its tile.
    func open(_ i: Int, from tile: CGRect, playing: Movie? = nil) {
        for n in shots.indices { shots[n].isLeaving = true }
        shots.append(Shot(item: i, x: spring(tile.midX), y: spring(tile.midY), w: spring(tile.width), h: spring(tile.height)))
        aim(shots.count - 1, at: fit(i))
        layers.append(Layer(color: Style.inks[ink(i)], origin: CGPoint(x: tile.midX, y: tile.midY), radius: 0, speed: 1))
        if calm { still() }
        start(i, playing)
    }

    /// Everything is where it should end up, right now.
    private func still() {
        shots.removeAll(where: \.isLeaving)
        for n in shots.indices { for k in [\Shot.x, \.y, \.w, \.h] { shots[n][keyPath: k].jump(to: shots[n][keyPath: k].goal) } }
        layers = layers.suffix(1).filter { $0.speed > 0 }
        for n in layers.indices { layers[n].radius = far }
    }

    /// From here, a circle covers every corner of the screen.
    private var far: Double { hypot(screen.width, screen.height) + 210 }

    /// The next one pushes this one off the screen.
    func turn(to i: Int, direction: Double) {
        guard let old = shots.indices.last else { return }
        let r = fit(i)
        shots[old].isLeaving = true
        shots[old].x.goal = screen.width / 2 - direction * (screen.width / 2 + shots[old].w.value / 2 + 40)
        shots[old].x.response = 0.5; shots[old].x.damping = 1
        shots.append(Shot(item: i, x: spring(screen.width / 2 + direction * (screen.width / 2 + r.width / 2 + 40), 0.46, 0.84), y: spring(r.midY), w: spring(r.width), h: spring(r.height)))
        aim(shots.count - 1, at: r)
        layers.append(Layer(color: Style.inks[ink(i)], origin: CGPoint(x: screen.width / 2 + direction * screen.width / 2, y: r.midY), radius: 0, speed: 1))
        if layers.count > 4 { layers.removeFirst(layers.count - 4) }
        if calm { still() }
        start(i)
    }

    /// Back to its tile. `tile` is where that is now.
    func close() {
        guard let n = shots.indices.last, item != nil else { return }
        item = nil; print = nil
        zoom.goal = 1; panX.goal = 0; panY.goal = 0
        shots[n].isLeaving = true; shots[n].isGoingHome = true
        movie?.stop(); movie = nil; flipbook += 1
        strip.close()
        if let top = layers.last { layers = [Layer(color: top.color, origin: top.origin, radius: min(top.radius, far - 20), speed: -1)] }
        if calm { still(); isTurned = true }
    }

    private func start(_ i: Int, _ playing: Movie? = nil) {
        item = i; print = nil
        zoom.goal = 1; panX.goal = 0; panY.goal = 0
        movie?.stop(); movie = nil; flipbook += 1
        let source = items()[i]
        if source.isVideo {
            let r = fit(i), longest = Int(max(r.width, r.height) * scale), movie = playing ?? Movie(device: renderer.device)
            self.movie = movie
            movie.isMuted = isMuted
            shots[shots.count - 1].movie = movie
            shots[shots.count - 1].isRunning = playing != nil
            strip.open(below: r, screen: screen)
            if let asset = movie.asset { movie.enlarge(to: longest); strip.load(asset); return }
            Task {
                let asset: AVAsset? = switch source.place { case .file(let path): AVURLAsset(url: URL(filePath: path)); case .asset(let n): await photos.video(n) }
                guard let asset, self.movie === movie else { return }
                await movie.play(asset, longest: longest)
                if self.movie === movie { strip.load(asset) }
            }
        } else {
            strip.close()
            load(i)
            if let path = source.path, ["gif", "webp", "png"].contains((path as NSString).pathExtension.lowercased()) { flip(path, i) }
        }
    }

    /// Reads the whole picture, at the size of the screen, without holding anything up.
    func load(_ i: Int, longest: Int? = nil) {
        let source = items()[i]
        if source.isVideo || loading.contains(i) || (longest == nil && full.contains { $0.item == i }) { return }
        loading.insert(i)
        let r = fit(i), pixels = longest ?? Int(max(r.width, r.height) * scale), photos = photos, renderer = renderer
        Task {
            let texture = await Task.detached(priority: .userInitiated) { () -> Sent<MTLTexture>? in
                guard let image = Decode.image(source, longest: pixels, photos: photos, original: true) else { return nil }
                return renderer.texture(Decode.pixels(image, width: image.width, height: image.height), width: image.width, height: image.height).map(Sent.init)
            }.value
            loading.remove(i)
            guard let texture else { return }
            full.removeAll { $0.item == i }
            full.append((i, texture.value))
            if full.count > 7 { full.removeFirst() }
        }
    }

    /// Moving pictures (GIF and friends) play by themselves. Every frame is made ready on another thread, just before its turn.
    private func flip(_ path: String, _ i: Int) {
        let mine = flipbook, renderer = renderer
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let source = CGImageSourceCreateWithURL(URL(filePath: path) as CFURL, nil) else { return }
            let count = CGImageSourceGetCount(source)
            guard count > 1 else { return }
            var n = 0, turn = ContinuousClock.now
            while true {
                let next = autoreleasepool { Decode.frame(source, n).flatMap { image in renderer.texture(Decode.pixels(image, width: image.width, height: image.height), width: image.width, height: image.height).map(Sent.init) } }
                try? await Task.sleep(until: turn)
                guard await self?.show(next, i, mine) == true else { return }
                // Too slow for its own speed? Then it takes the time it needs.
                turn = max(turn, .now) + .seconds(Decode.time(source, n))
                n = (n + 1) % count
            }
        }
    }

    /// The next frame of a moving picture. False once you've moved on.
    private func show(_ frame: Sent<MTLTexture>?, _ i: Int, _ turn: Int) -> Bool {
        guard flipbook == turn else { return false }
        if let frame { full.removeAll { $0.item == i }; full.append((i, frame.value)); isTurned = true }
        return true
    }

    // MARK: Looking closer

    func pinch(_ factor: Double, at p: CGPoint) {
        guard item != nil, let s = shots.last else { return }
        let old = zoom.goal, new = clamp(old * factor, 1, 12)
        // The point under your fingers stays there.
        panX.goal = (p.x - s.x.goal) - ((p.x - s.x.goal) - panX.goal) * new / old
        panY.goal = (p.y - s.y.goal) - ((p.y - s.y.goal) - panY.goal) * new / old
        zoom.goal = new
        hold()
        if new > 1.3, let i = item, let t = full.first(where: { $0.item == i })?.texture {
            let original = Int(max(items()[i].width, items()[i].height))
            if max(t.width, t.height) < min(original, 8192) - 8 { load(i, longest: 8192) }
        }
    }

    func pan(_ dx: Double, _ dy: Double) { panX.goal += dx; panY.goal += dy; hold() }

    /// The picture can't leave the screen.
    private func hold() {
        guard let s = shots.last else { return }
        let x = max(0, (s.w.goal * zoom.goal - screen.width) / 2 + 40), y = max(0, (s.h.goal * zoom.goal - screen.height) / 2 + 40)
        panX.goal = zoom.goal <= 1 ? 0 : clamp(panX.goal, -x, x)
        panY.goal = zoom.goal <= 1 ? 0 : clamp(panY.goal, -y, y)
    }

    func contains(_ p: CGPoint) -> Bool { shots.last.map { abs(p.x - $0.x.value - panX.value) < $0.w.value / 2 * zoom.value && abs(p.y - $0.y.value - panY.value) < $0.h.value / 2 * zoom.value } ?? false }

    var frame: CGRect { shots.last.map { CGRect(x: $0.x.goal - $0.w.goal / 2, y: $0.y.goal - $0.h.goal / 2, width: $0.w.goal, height: $0.h.goal) } ?? .zero }

    func togglePlay() { movie?.toggle() }
    func grab() { movie?.hold() }
    func letGo() { movie?.letGo() }
    func seek(to seconds: Double) { movie?.seek(to: seconds) }
    func nudge(_ way: Int) { movie?.nudge(way) }
    var isMovie: Bool { movie != nil }
    var isPlaying: Bool { movie?.isPlaying == true }
    var time: (now: Double, all: Double)? { movie?.time }

    // MARK: Time

    /// `tile` says where a photo's tile is on the wall. Returns true if something changed.
    func step(_ dt: Double, tile: (Int) -> CGRect?) -> Bool {
        clock += dt
        var changed = isTurned || isDeveloping
        isTurned = false
        guard isBusy else { return changed }
        for n in shots.indices.reversed() {
            if shots[n].isGoingHome {
                if let r = tile(shots[n].item) { aim(n, at: r) } else { shots[n].w.goal = 0; shots[n].h.goal = 0 }
                for k in [\Shot.x, \.y, \.w, \.h] { shots[n][keyPath: k].response = 0.36; shots[n][keyPath: k].damping = 0.9 }
            }
            shots[n].x.step(dt); shots[n].y.step(dt); shots[n].w.step(dt); shots[n].h.step(dt)
            shots[n].age += dt
            let i = shots[n].item
            if shots[n].sharpSince == nil, full.contains(where: { $0.item == i }) { shots[n].sharpSince = max(shots[n].age, 0.24) }
            let s = shots[n], isStill = s.x.isSettled && s.y.isSettled && s.w.isSettled && s.h.isSettled
            if !isStill || s.age - (s.sharpSince ?? s.age) < 0.5 || s.age < 1 { changed = true }
            let isGone = s.isGoingHome ? abs(s.w.value - s.w.goal) < 1.5 && abs(s.x.value - s.x.goal) < 1.5 && abs(s.y.value - s.y.goal) < 1.5 : s.isLeaving && isStill
            if isGone { shots.remove(at: n) }
        }
        for n in layers.indices {
            // Fast at first, and then it keeps going until every corner is covered.
            let r = layers[n].radius
            if layers[n].speed > 0, r < far { layers[n].radius = min(far, r + dt * (900 + r * 4.6)); changed = true }
            if layers[n].speed < 0 {
                if let last = shots.last, last.isGoingHome { layers[n].origin = CGPoint(x: last.x.goal, y: last.y.goal) }
                layers[n].radius = r - dt * (1100 + r * 5.2); changed = true
            }
        }
        layers.removeAll { $0.radius <= 0 && $0.speed < 0 }
        if let covered = layers.lastIndex(where: { $0.radius >= far }), covered > 0 { layers.removeFirst(covered) }
        zoom.step(dt); panX.step(dt); panY.step(dt)
        if !(zoom.isSettled && panX.isSettled && panY.isSettled) { changed = true }
        if movie?.update(dt) == true { changed = true }
        return changed
    }

    // MARK: Drawing

    func drawColor(_ pen: Renderer.Pen) {
        for l in layers { pen.wipe(Wipe(color: Color.p3(l.color), origin: SIMD2(Float(l.origin.x), Float(l.origin.y)), radius: Float(l.radius))) }
    }

    /// `rough` draws what there is until the full picture has been read.
    func drawPhotos(_ pen: Renderer.Pen, rough: (_ item: Int, _ frame: CGRect, _ detail: Float) -> Void) {
        for (n, s) in shots.enumerated() {
            let isTop = n == shots.count - 1, z = isTop ? zoom.value : 1, w = max(1, s.w.value * z), h = max(1, s.h.value * z)
            let x = s.x.value + (isTop ? panX.value : 0), y = s.y.value + (isTop ? panY.value : 0)
            var photo = Photo(center: SIMD2(Float(x), Float(y)), size: SIMD2(Float(w), Float(h)), crop: Photo.middle(aspect(s.item), shape: Float(w / h)), corner: Float(Style.step(min(w, h) * 0.55)))
            if let movie = s.movie, let frame = movie.frame, s.age > 0.4 || s.isRunning {
                photo.turn = movie.turn
                pen.photo(photo, frame)
            } else if let p = print, p.item == s.item, clock - printed > 0.3 || calm { pen.photo(photo, p.texture) } else if let t = full.first(where: { $0.item == s.item })?.texture, let since = s.sharpSince, s.age >= since {
                let step = Int((s.age - since) / 0.05)
                photo.blocks = step > 5 ? 0 : 48 * exp2(Float(step))
                if print?.item == s.item { photo.blocks = 48 * exp2(Float(max(0, 5 - Int((clock - printed) / 0.05)))) }
                pen.photo(photo, t)
            } else {
                rough(s.item, CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h), Float(min(1, 0.45 + s.age * 2.4)))
            }
        }
    }
}

/// Hands something to another thread that is known to be safe there.
nonisolated struct Sent<T>: @unchecked Sendable { let value: T }
