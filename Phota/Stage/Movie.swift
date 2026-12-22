import AVFoundation
import CoreVideo
import Metal
import QuartzCore
import VideoToolbox

/// A video that plays inside a frame of ours, over and over.
final class Movie {
    private(set) var frame: MTLTexture?
    /// Phones often film sideways. This turns the picture upright.
    private(set) var turn = SIMD4<Float>(1, 0, 0, 1)
    private let player = AVPlayer(), device: MTLDevice
    private var output: AVPlayerItemVideoOutput?, size = CGSize.zero
    private var cache: CVMetalTextureCache?, held: CVMetalTexture?
    private var loop: (any NSObjectProtocol)?
    private(set) var isPlaying = true
    private(set) var asset: AVAsset?
    /// Where you want to be, in seconds, while the player is still looking for it.
    private var wish: Double?, isSeeking = false, isHeld = false, isOver = false
    /// The sound comes in softly.
    private var loudness: Float = 0
    var isMuted = false { didSet { player.isMuted = isMuted } }

    /// macOS can play a few more kinds of video than it lets on.
    static let moreKinds: Void = { for kind in [kCMVideoCodecType_VP9, kCMVideoCodecType_AV1] { VTRegisterSupplementalVideoDecoderIfAvailable(kind) } }()

    init(device: MTLDevice) {
        self.device = device
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        player.actionAtItemEnd = .none
        player.volume = 0
    }

    /// Frames are never made bigger than `longest` pixels.
    func play(_ asset: AVAsset, longest: Int) async {
        self.asset = asset
        if let track = try? await asset.loadTracks(withMediaType: .video).first, let (t, s) = try? await track.load(.preferredTransform, .naturalSize) {
            turn = SIMD4(Float(t.a), Float(t.c), Float(t.b), Float(t.d))
            size = s
        }
        guard !isOver else { return }
        let item = AVPlayerItem(asset: asset)
        connect(item, longest)
        loop = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak player] _ in
            MainActor.assumeIsolated { _ = player?.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: { _ in }) }
        }
        player.replaceCurrentItem(with: item)
        if isPlaying, !isHeld { player.play() }
    }

    /// It was small, and now it fills the screen.
    func enlarge(to longest: Int) { if let item = player.currentItem { connect(item, longest) } }

    private func connect(_ item: AVPlayerItem, _ longest: Int) {
        let color: [String: any Sendable] = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_P3_D65, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
        var wanted: [String: any Sendable] = [AVVideoColorPropertiesKey: color, kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA), kCVPixelBufferMetalCompatibilityKey as String: true]
        let k = Double(longest) / max(1, abs(size.width), abs(size.height))
        if size.width > 1, k < 1 {
            wanted[kCVPixelBufferWidthKey as String] = max(2, Int(size.width * k / 2) * 2)
            wanted[kCVPixelBufferHeightKey as String] = max(2, Int(size.height * k / 2) * 2)
        }
        let new = AVPlayerItemVideoOutput(outputSettings: wanted)
        if let output { item.remove(output) }
        item.add(new)
        output = new
    }

    func toggle() { isPlaying.toggle(); isPlaying ? player.play() : player.pause() }

    /// Fades out, so it never ends with a click.
    func stop() {
        isPlaying = false; isOver = true
        if let loop { NotificationCenter.default.removeObserver(loop) }
        let player = player, loud = player.volume
        Task {
            if loud > 0, !player.isMuted { for k in 1...6 { player.volume = loud * (1 - Float(k) / 6); try? await Task.sleep(for: .milliseconds(22)) } }
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
    }

    // MARK: Time

    /// Seconds played, and in total.
    var time: (now: Double, all: Double)? {
        guard let item = player.currentItem, item.duration.isNumeric, item.duration.seconds > 0 else { return nil }
        return (wish ?? player.currentTime().seconds, item.duration.seconds)
    }

    /// While you drag, the video stands still wherever you are.
    func hold() { isHeld = true; player.pause() }

    func letGo() {
        isHeld = false
        if let wish { seek(to: wish) } else if isPlaying { player.play() }
    }

    func seek(to seconds: Double) {
        guard let all = time?.all else { return }
        wish = clamp(seconds, 0, max(0, all - 0.04))
        if !isSeeking { chase() }
    }

    /// Looks up one place at a time. By the time it's there you may want to be somewhere else.
    private func chase() {
        guard let goal = wish else { return }
        isSeeking = true
        let near = isHeld ? CMTime(value: 1, timescale: 12) : .zero
        player.seek(to: CMTime(seconds: goal, preferredTimescale: 600), toleranceBefore: near, toleranceAfter: near) { [weak self] _ in
            Task { @MainActor in self?.arrived(goal) }
        }
    }

    private func arrived(_ goal: Double) {
        isSeeking = false
        if let wish, wish != goal { return chase() }
        guard !isHeld else { return }
        wish = nil
        if isPlaying { player.play() }
    }

    /// One picture on, or back.
    func nudge(_ way: Int) {
        if isPlaying { toggle() }
        player.currentItem?.step(byCount: way)
    }

    /// Picks up the newest frame. True if there was one.
    func update(_ dt: Double) -> Bool {
        if isPlaying, !isMuted, loudness < 1, frame != nil { loudness = min(1, loudness + Float(dt) / 0.3); player.volume = loudness }
        guard let output, let cache else { return false }
        let time = output.itemTime(forHostTime: CACurrentMediaTime())
        guard output.hasNewPixelBuffer(forItemTime: time), let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) else { return false }
        var made: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, buffer, nil, .bgra8Unorm, CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 0, &made)
        guard let made, let texture = CVMetalTextureGetTexture(made) else { return false }
        held = made
        frame = texture
        return true
    }
}

/// Plays the video you point at, right there in its tile, without sound.
final class Reel {
    /// How long you have to stay on it before it starts.
    private static let patience = 0.14, side = 640
    private let device: MTLDevice, photos: PhotosLibrary
    private(set) var item: Int?
    private var movie: Movie?, now = 0.0, since = 0.0, shown: Double?

    init(device: MTLDevice, photos: PhotosLibrary) { self.device = device; self.photos = photos }

    var isPlaying: Bool { shown != nil }

    /// You're on this one now, or on nothing that moves.
    func point(at i: Int?) {
        guard i != item else { return }
        movie?.stop()
        (item, movie, shown, since) = (i, nil, nil, now)
    }

    func step(_ dt: Double, _ source: (Int) -> Item) -> Bool {
        now += dt
        guard let i = item else { return false }
        if movie == nil, now - since > Reel.patience {
            let new = Movie(device: device), place = source(i).place
            new.isMuted = true
            movie = new
            Task {
                let asset: AVAsset? = switch place { case .file(let path): AVURLAsset(url: URL(filePath: path)); case .asset(let n): await photos.video(n) }
                if let asset, movie === new { await new.play(asset, longest: Reel.side) }
            }
        }
        let isNew = movie?.update(dt) ?? false
        if shown == nil, movie?.frame != nil { shown = now }
        return isNew || (shown.map { now - $0 < 0.4 } ?? false)
    }

    /// Hands over the video while it plays, so opening it doesn't start it again.
    func take(_ i: Int) -> Movie? {
        guard i == item, let movie, movie.frame != nil else { return nil }
        (item, self.movie, shown) = (nil, nil, nil)
        return movie
    }

    /// It comes out of the big pixels of the tile.
    func draw(_ pen: Renderer.Pen, in r: CGRect, aspect: Float, corner: Double) {
        guard let movie, let frame = movie.frame, let shown else { return }
        let step = Int((now - shown) / 0.06)
        pen.photo(Photo(center: SIMD2(Float(r.midX), Float(r.midY)), size: SIMD2(Float(r.width), Float(r.height)), turn: movie.turn, crop: Photo.middle(aspect), blocks: step > 4 ? 0 : 6 * exp2(Float(step)), corner: Float(corner)), frame)
    }
}
