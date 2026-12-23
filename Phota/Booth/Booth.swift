import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import simd

/// Turns any photo into pixel art, in the style of Phota: big blocks, few colours, and dots where two colours meet.
nonisolated enum Booth {
    /// How many blocks the long side gets, from fine to rough.
    static let sizes = [96, 64, 44]

    struct Print: Sendable { var width: Int, height: Int, dots: [SIMD4<UInt8>] }

    static func develop(_ image: CGImage, blocks: Int) -> Print {
        let long = max(image.width, image.height), w = max(8, Int((Double(image.width) / Double(long) * Double(blocks)).rounded())), h = max(8, Int((Double(image.height) / Double(long) * Double(blocks)).rounded()))
        // Three samples per block each way. The one in the middle counts most, so eyes and edges stay sharp.
        let k = 3, fine = Decode.pixels(image, width: w * k, height: h * k)
        var soft = [SIMD3<Float>](repeating: .zero, count: w * h)
        for y in 0..<h { for x in 0..<w {
            var sum = SIMD3<Float>.zero, all: Float = 0
            for b in 0..<k { for a in 0..<k { let p = fine[(y * k + b) * w * k + x * k + a], v: Float = a == 1 && b == 1 ? 2.4 : 1; sum += SIMD3(Float(p.x), Float(p.y), Float(p.z)) / 255 * v; all += v } }
            soft[y * w + x] = Color.lab(SIMD4(sum / all, 1))
        } }

        // The darkest becomes dark and the lightest light, and the colours sing a bit louder.
        let lights = soft.map(\.x).sorted(), low = lights[lights.count / 50], high = lights[lights.count - 1 - lights.count / 50], span = max(0.18, high - low)
        let tones = soft.map { c in SIMD3(min(1, max(0, 0.45 * c.x + 0.55 * (0.08 + (c.x - low) / span * 0.88))), c.y * 1.32, c.z * 1.32) }
        // Whatever stands out from what's around it stands out more.
        var sharp = tones
        for y in 0..<h { for x in 0..<w {
            var around = SIMD3<Float>.zero, n: Float = 0
            for (a, b) in [(-1, 0), (1, 0), (0, -1), (0, 1)] where x + a >= 0 && x + a < w && y + b >= 0 && y + b < h { around += tones[(y + b) * w + x + a]; n += 1 }
            var c = tones[y * w + x]
            c.x = min(1, max(0, c.x + (c.x - around.x / n) * 0.45))
            sharp[y * w + x] = c
        } }

        let colors = palette(sharp, blocks > 80 ? 24 : blocks > 50 ? 18 : 14)
        // Ordered dots, the way old computers did it. Only where two colours are nearly as good, so a face stays calm.
        let order: [Float] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]
        var out = [SIMD4<UInt8>](repeating: .zero, count: w * h)
        let bytes = colors.map(rgb)
        for y in 0..<h { for x in 0..<w {
            let c = sharp[y * w + x]
            var best = (0, Float.infinity), next = (0, Float.infinity)
            for (n, p) in colors.enumerated() { let d = away(c, p); if d < best.1 { next = best; best = (n, d) } else if d < next.1 { next = (n, d) } }
            let a = best.1.squareRoot(), b = next.1.squareRoot(), part = a / max(0.0001, a + b), limit = (order[(y & 3) * 4 + (x & 3)] + 0.5) / 16
            let isClose = simd_length(colors[best.0] - colors[next.0]) < 0.20
            out[y * w + x] = bytes[isClose && part > 0.30 && part > 0.30 + limit * 0.20 ? next.0 : best.0]
        } }
        return Print(width: w, height: h, dots: out)
    }

    private static func away(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { let d = (a - b) * [0.9, 1.5, 1.5]; return simd_dot(d, d) }

    /// The colours that say most about the picture: start far apart, and then each settles in the middle of its own.
    private static func palette(_ all: [SIMD3<Float>], _ many: Int) -> [SIMD3<Float>] {
        var chosen = [all.min { $0.x < $1.x }!, all.max { $0.x < $1.x }!]
        var near = all.map { min(away($0, chosen[0]), away($0, chosen[1])) }
        while chosen.count < many {
            // Far from everything so far, but not a single stray dot.
            guard let n = near.indices.max(by: { near[$0] < near[$1] }), near[n] > 0.0004 else { break }
            chosen.append(all[n])
            for i in all.indices { near[i] = min(near[i], away(all[i], all[n])) }
        }
        for _ in 0..<9 {
            var sum = [SIMD3<Float>](repeating: .zero, count: chosen.count), count = [Float](repeating: 0, count: chosen.count)
            for c in all { var best = 0, least = Float.infinity; for (n, p) in chosen.enumerated() { let d = away(c, p); if d < least { least = d; best = n } }; sum[best] += c; count[best] += 1 }
            for n in chosen.indices where count[n] > 0 { chosen[n] = sum[n] / count[n] }
        }
        return chosen
    }

    /// From the eye's colours back to the screen's.
    private static func rgb(_ c: SIMD3<Float>) -> SIMD4<UInt8> {
        let l = c.x + 0.3963378 * c.y + 0.2158038 * c.z, m = c.x - 0.1055613 * c.y - 0.0638542 * c.z, s = c.x - 0.0894842 * c.y - 1.2914855 * c.z
        let l3 = l * l * l, m3 = m * m * m, s3 = s * s * s
        // Turned back with the same numbers it came in with: the colour space of the screen.
        let m0 = SIMD3<Float>(0.4813799, 0.2288320, 0.0839458), m1 = SIMD3<Float>(0.4621185, 0.6532168, 0.2241453), m2 = SIMD3<Float>(0.0565016, 0.1179512, 0.6919089)
        let back = simd_float3x3(m0, m1, m2).inverse, v = back * SIMD3(l3, m3, s3)
        func gamma(_ v: Float) -> Float { let v = min(1, max(0, v)); return v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        return SIMD4(UInt8((gamma(v.x) * 255).rounded()), UInt8((gamma(v.y) * 255).rounded()), UInt8((gamma(v.z) * 255).rounded()), 255)
    }

    /// The same picture with big blocks, sharp at any size.
    static func enlarge(_ p: Print, to longest: Int = 2048) -> (dots: [SIMD4<UInt8>], width: Int, height: Int) {
        let k = max(1, longest / max(p.width, p.height)), w = p.width * k, h = p.height * k
        var out = [SIMD4<UInt8>](repeating: .zero, count: w * h)
        for y in 0..<h { for x in 0..<w { out[y * w + x] = p.dots[y / k * p.width + x / k] } }
        return (out, w, h)
    }

    static func write(_ p: Print, to file: URL) -> Bool {
        var (dots, w, h) = enlarge(p)
        return dots.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: Color.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let image = c.makeImage(),
                  let to = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
            CGImageDestinationAddImage(to, image, nil)
            return CGImageDestinationFinalize(to)
        }
    }

    static func open(_ path: String) -> CGImage? {
        CGImageSourceCreateWithURL(URL(filePath: path) as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 640] as CFDictionary) }
    }

    /// A place for it that isn't taken yet.
    static func place(_ name: String, in room: URL) -> URL {
        let folder = room.appending(path: "photo booth", directoryHint: .isDirectory), base = (name as NSString).deletingPathExtension.replacing(#/[\/:]/#, with: " ")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for n in 1...999 { let f = folder.appending(path: (base.isEmpty ? "photo" : base) + (n == 1 ? "" : " \(n)") + ".png"); if !FileManager.default.fileExists(atPath: f.path) { return f } }
        return folder.appending(path: UUID().uuidString + ".png")
    }
}
