import AVFoundation
import CoreGraphics
import ImageIO

/// Opens pictures. Everything here runs on background threads.
nonisolated enum Decode {
    /// The whole picture, upright, at least `short` pixels on its short side if it has that many.
    static func image(_ item: Item, short: Int, photos: PhotosLibrary) -> CGImage? {
        let longest = Int(Float(short) * max(1.02, min(4, max(item.aspect, 1 / item.aspect))))
        return image(item, longest: longest, photos: photos)
    }

    static func image(_ item: Item, longest: Int, photos: PhotosLibrary, original: Bool = false) -> CGImage? {
        switch item.place {
        case .asset(let i): return photos.image(i, longest: longest, original: original)
        case .file(let path):
            let url = URL(filePath: path)
            return item.isVideo ? poster(AVURLAsset(url: url), longest: longest) : picture(url, longest: longest, aspect: item.aspect, quick: !original && longest < 200)
        }
    }

    private static func picture(_ url: URL, longest: Int, aspect: Float, quick: Bool) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options = [kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: longest, kCGImageSourceShouldCache: false] as [CFString: Any]
        // Cameras leave a small copy in the file. That's quicker, unless they gave it black bars.
        if quick, let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
           min(small.width, small.height) >= 48, abs(Float(small.width) / Float(small.height) / aspect - 1) < 0.03 { return small }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options.merging([kCGImageSourceCreateThumbnailFromImageAlways: true]) { $1 } as CFDictionary)
    }

    /// One frame of a moving picture, no bigger than a screen.
    static func frame(_ source: CGImageSource, _ n: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, n, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2048, kCGImageSourceShouldCache: false] as CFDictionary)
    }

    /// How long that frame stays, in seconds. Very short times are mistakes: browsers make a tenth of a second of those, and so do we.
    static func time(_ source: CGImageSource, _ n: Int) -> Double {
        let info = CGImageSourceCopyPropertiesAtIndex(source, n, nil) as? [CFString: Any]
        for (kind, exact, rounded) in [(kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime), (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime), (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime)] {
            guard let part = info?[kind] as? [CFString: Any], let s = (part[exact] ?? part[rounded]) as? Double else { continue }
            return s < 0.011 ? 0.1 : s
        }
        return 0.1
    }

    /// A frame from the start of a video. If there's nothing to see yet, because it starts in the dark, one from further on.
    static func poster(_ asset: AVAsset, longest: Int) -> CGImage? {
        // Asking for many at once can go wrong. Then it goes right the second time.
        guard let first = shot(asset, longest) ?? shot(asset, longest) else { return nil }
        let look = contrast(first)
        guard look.light < 14 || look.spread < 3 else { return first }
        return ([first] + [0.12, 0.35, 0.6].compactMap { shot(asset, longest, $0) }).max { contrast($0).spread < contrast($1).spread }
    }

    /// One frame: from the start, or from somewhere between 0 and 1.
    private static func shot(_ asset: AVAsset, _ longest: Int, _ part: Double? = nil) -> CGImage? {
        final class Box: @unchecked Sendable { var image: CGImage? }
        let box = Box(), done = DispatchSemaphore(value: 0), asset = Sent(value: asset)
        Task.detached(priority: .userInitiated) {
            defer { done.signal() }
            var moment = CMTime(seconds: 0.6, preferredTimescale: 600)
            if let part { guard let all = try? await asset.value.load(.duration), all.isNumeric else { return }; moment = CMTimeMultiplyByFloat64(all, multiplier: part) }
            let maker = AVAssetImageGenerator(asset: asset.value)
            maker.appliesPreferredTrackTransform = true
            maker.maximumSize = CGSize(width: longest, height: longest)
            maker.requestedTimeToleranceBefore = .positiveInfinity
            maker.requestedTimeToleranceAfter = .positiveInfinity
            box.image = try? await maker.image(at: moment).image
        }
        return done.wait(timeout: .now() + 12) == .success ? box.image : nil
    }

    /// How light a picture is, and how much that differs from place to place. Black or one even colour has nothing to see.
    private static func contrast(_ image: CGImage) -> (light: Float, spread: Float) {
        let light = pixels(image, width: 16, height: 16).map { (Float($0.x) + 2 * Float($0.y) + Float($0.z)) / 4 }, middle = light.reduce(0, +) / 256
        return (middle, light.reduce(0) { $0 + abs($1 - middle) } / 256)
    }

    /// Four moments spread over a video, and how many seconds it lasts.
    static func moments(_ item: Item, longest: Int, photos: PhotosLibrary) -> (frames: [CGImage], seconds: Double) {
        // Videos that are only in the Photos library would have to be downloaded first. One frame is enough for those.
        guard case .file(let path) = item.place else { return ([], 0) }
        final class Box: @unchecked Sendable { var frames: [CGImage] = [], seconds = 0.0 }
        let box = Box(), done = DispatchSemaphore(value: 0)
        Task.detached(priority: .userInitiated) {
            defer { done.signal() }
            let asset = AVURLAsset(url: URL(filePath: path))
            guard let length = try? await asset.load(.duration), length.isNumeric, length.seconds > 0 else { return }
            box.seconds = length.seconds
            let maker = AVAssetImageGenerator(asset: asset)
            maker.appliesPreferredTrackTransform = true
            maker.maximumSize = CGSize(width: longest, height: longest)
            maker.requestedTimeToleranceBefore = .positiveInfinity
            maker.requestedTimeToleranceAfter = .positiveInfinity
            for await shot in maker.images(for: [0.1, 0.37, 0.63, 0.9].map { CMTime(seconds: $0 * length.seconds, preferredTimescale: 600) }) {
                if let image = try? shot.image { box.frames.append(image) }
            }
        }
        return done.wait(timeout: .now() + 15) == .success ? (box.frames, box.seconds) : ([], 0)
    }

    /// Draws a picture at a size, in the colours of the screen. See-through pictures get a background they stand out from.
    static func pixels(_ image: CGImage, width: Int, height: Int) -> [SIMD4<UInt8>] {
        var out = [SIMD4<UInt8>](repeating: .zero, count: width * height)
        out.withUnsafeMutableBytes { bytes in
            let ctx = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: Color.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            ctx?.interpolationQuality = .high
            ctx?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        guard ![.none, .noneSkipLast, .noneSkipFirst].contains(image.alphaInfo) else { return out }
        var light = 0, solid = 0
        for i in stride(from: 0, to: out.count, by: max(1, out.count / 4096)) { let p = out[i]; light += Int(p.x) + 2 * Int(p.y) + Int(p.z); solid += Int(p.w) }
        guard solid < 250 * min(4096, out.count) else { return out }
        let back = light < 4 * solid * 6 / 10 ? SIMD4<UInt16>(255, 247, 226, 255) : SIMD4<UInt16>(27, 29, 34, 255)
        for i in out.indices where out[i].w < 255 {
            let rest = UInt16(255 - out[i].w), under = (back &* rest) / 255
            out[i] = SIMD4<UInt8>(truncatingIfNeeded: SIMD4<UInt16>(truncatingIfNeeded: out[i]) &+ under)
        }
        return out
    }
}
