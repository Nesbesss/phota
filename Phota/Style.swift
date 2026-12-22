import CoreGraphics
import simd

/// Every colour and size in Phota. Change the look here.
enum Style {
    static let paper: UInt32 = 0xFFF7E0, ink: UInt32 = 0x0D1210
    static let tongue: UInt32 = 0xFF4B3E, wing: UInt32 = 0xBFE9F5

    /// The colour of the whole screen behind an open photo: whichever is closest to the photo.
    nonisolated static let inks: [UInt32] = [
        0xD8C9A6, 0xFFE38A, 0xFFC23C, 0xFF8A2B, 0xFF4B3E, 0xB3263A, 0xFF8FA3, 0xD94F9B, 0x7B3F8C, 0x3B2A5E, 0x2F4FA8, 0x3D9BE9,
        0x8FD9F2, 0x1F8A8A, 0x24613A, 0x173F2B, 0xA8B84A, 0x5C6B2E, 0x8A5A34, 0x4A3226, 0x8F9396, 0x4C5258, 0x1B1D22,
    ]

    /// Photos that are still being read, from the newest to the oldest: an old arcade sunset.
    static let sunset: [UInt32] = [0x2A1B4E, 0x4B2A78, 0x8E3A8C, 0xD94F9B, 0xFF4B3E, 0xFF8A2B, 0xFFC23C, 0xFFE38A]

    /// One pixel of the frog, and one pixel of the lettering, in points: alone in the middle, and on its perch below the wall.
    static let home = (frog: 6.0, text: 3.0), perch = (frog: 4.0, text: 2.0)

    /// The space around the wall. The frog sits in the space below it.
    static let margin = 28.0, below = 122.0
    /// How far the top of the time line of a video is from the bottom of the screen.
    static let strip = 106.0
    static let largestTile = 230.0
    static func gap(_ pitch: Double) -> Double { pitch < 7 ? 0.5 : pitch < 24 ? 1 : pitch < 60 ? 2 : pitch < 120 ? 3 : 4 }
    /// Corners are cut like stairs. This is the height of one step.
    static func step(_ side: Double) -> Double { side < 22 ? 0 : (side / 44).rounded(.up) }
}

/// Colours are written as sRGB hex and shown in Display P3, the colour space of the screen.
nonisolated enum Color {
    static let space = CGColorSpace(name: CGColorSpace.displayP3)!

    static func p3(_ hex: UInt32) -> SIMD4<Float> {
        let c = CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        let p = c.converted(to: space, intent: .defaultIntent, options: nil)?.components ?? [0, 0, 0]
        return SIMD4(Float(p[0]), Float(p[1]), Float(p[2]), 1)
    }

    static func bytes(_ c: SIMD4<Float>) -> SIMD4<UInt8> { SIMD4<UInt8>((c.clamped(lowerBound: .zero, upperBound: .one) * 255).rounded(.toNearestOrAwayFromZero)) }

    /// Four bytes in one number, the way the shaders read a colour.
    static func packed(_ c: SIMD4<UInt8>) -> UInt32 { UInt32(c.x) | UInt32(c.y) << 8 | UInt32(c.z) << 16 | UInt32(c.w) << 24 }
    static func packed(_ hex: UInt32) -> UInt32 { packed(bytes(p3(hex))) }

    /// Somewhere between two colours.
    static func mix(_ a: UInt32, _ b: UInt32, _ k: Double) -> UInt32 {
        func part(_ shift: UInt32) -> UInt32 { UInt32((Double(a >> shift & 255) * (1 - k) + Double(b >> shift & 255) * k).rounded()) << shift }
        return part(16) | part(8) | part(0)
    }
    static func isLight(_ hex: UInt32) -> Bool { 0.30 * Double(hex >> 16 & 255) + 0.59 * Double(hex >> 8 & 255) + 0.11 * Double(hex & 255) > 128 }

    /// A perceptual colour (OKLab), so "closest" means closest to the eye.
    static func lab(_ c: SIMD4<Float>) -> SIMD3<Float> {
        func lin(_ v: Float) -> Float { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let r = lin(c.x), g = lin(c.y), b = lin(c.z)
        let l = cbrt(0.4813799 * r + 0.4621185 * g + 0.0565016 * b)
        let m = cbrt(0.2288320 * r + 0.6532168 * g + 0.1179512 * b)
        let s = cbrt(0.0839458 * r + 0.2241453 * g + 0.6919089 * b)
        return [0.2104543 * l + 0.7936178 * m - 0.0040720 * s, 1.9779985 * l - 2.4285922 * m + 0.4505937 * s, 0.0259040 * l + 0.7827718 * m - 0.8086758 * s]
    }

    private static let inkLabs = Style.inks.map { lab(p3($0)) }

    /// The ink that suits a picture best. Lively colours count for more than greys, so a grey street with a red car is red.
    static func ink(of pixels: some Sequence<SIMD4<UInt8>>) -> Int {
        var votes = [Float](repeating: 0, count: inkLabs.count)
        for p in pixels {
            let c = lab(SIMD4<Float>(p) / 255), chroma = (c.y * c.y + c.z * c.z).squareRoot()
            var best = 0, nearest = Float.infinity
            for (i, ink) in inkLabs.enumerated() {
                let d = simd_length_squared((c - ink) * [0.8, 1.6, 1.6])
                if d < nearest { nearest = d; best = i }
            }
            votes[best] += 0.03 + chroma
        }
        return votes.indices.max { votes[$0] < votes[$1] } ?? 0
    }
}
