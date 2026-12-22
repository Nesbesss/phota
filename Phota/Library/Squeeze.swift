import simd

/// A square picture packed the way the graphics card likes it (BC1): half a byte per pixel, with ever smaller copies of itself down to 4 by 4.
nonisolated struct Squeezed {
    /// How many bytes a picture with this side takes, copies included.
    static func size(_ side: Int) -> Int { var s = side, n = 0; while s >= 4 { n += s * s / 2; s /= 2 }; return n }

    var bytes: [UInt64]
    /// The copy that is 16 by 16, for looking at colours.
    var tiny: [SIMD4<UInt8>]

    init(_ pixels: [SIMD4<UInt8>], side: Int) {
        bytes = []
        bytes.reserveCapacity(Squeezed.size(side) / 8)
        tiny = []
        var pixels = pixels, side = side
        while side >= 4 {
            if side == 16 { tiny = pixels }
            pixels.withUnsafeBufferPointer { p in
                for y in stride(from: 0, to: side, by: 4) { for x in stride(from: 0, to: side, by: 4) { bytes.append(Squeezed.block(p, y * side + x, side)) } }
            }
            pixels = Squeezed.half(pixels, side)
            side /= 2
        }
    }

    static func half(_ p: [SIMD4<UInt8>], _ side: Int) -> [SIMD4<UInt8>] {
        let h = side / 2
        return [SIMD4<UInt8>](unsafeUninitializedCapacity: h * h) { out, n in
            p.withUnsafeBufferPointer { p in
                for y in 0..<h { for x in 0..<h {
                    let i = y * 2 * side + x * 2
                    let sum = SIMD4<UInt16>(truncatingIfNeeded: p[i]) &+ SIMD4<UInt16>(truncatingIfNeeded: p[i + 1]) &+ SIMD4<UInt16>(truncatingIfNeeded: p[i + side]) &+ SIMD4<UInt16>(truncatingIfNeeded: p[i + side + 1])
                    out[y * h + x] = SIMD4<UInt8>(truncatingIfNeeded: (sum &+ 2) &>> 2)
                } }
            }
            n = h * h
        }
    }

    /// Sixteen pixels become two colours and, for each pixel, how far it is between them.
    private static func block(_ p: UnsafeBufferPointer<SIMD4<UInt8>>, _ at: Int, _ side: Int) -> UInt64 {
        @inline(__always) func pixel(_ i: Int) -> SIMD4<Float> { SIMD4<Float>(p[at + (i >> 2) * side + (i & 3)]) }
        var low = pixel(0), high = low, sum = SIMD4<Float>.zero
        for i in 0..<16 { let c = pixel(i); low = simd_min(low, c); high = simd_max(high, c); sum += c }
        let mean = sum / 16
        var axis = high - low; axis.w = 0
        if simd_length_squared(axis) < 4 { let c = pack(mean); return UInt64(c) | UInt64(c) << 16 }
        // The line through the sixteen colours that fits them best.
        for _ in 0..<3 {
            var next = SIMD4<Float>.zero
            for i in 0..<16 { let d = pixel(i) - mean; next += d * simd_dot(d, axis) }
            next.w = 0
            let length = simd_length(next)
            if length < 0.001 { break }
            axis = next / length
        }
        axis = simd_normalize(axis)
        var t0 = Float.infinity, t1 = -Float.infinity
        for i in 0..<16 { let t = simd_dot(pixel(i) - mean, axis); t0 = min(t0, t); t1 = max(t1, t) }
        let inset = (t1 - t0) / 28
        var a = pack(mean + axis * (t1 - inset)), b = pack(mean + axis * (t0 + inset))
        if a == b { return UInt64(a) | UInt64(b) << 16 }
        if a < b { swap(&a, &b) }
        let from = unpack(a), way = unpack(b) - from, k = 3 / simd_length_squared(way)
        var bits: UInt32 = 0
        for i in 0..<16 {
            let step = Int(max(0, min(3, (simd_dot(pixel(i) - from, way) * k).rounded())))
            bits |= [0, 2, 3, 1][step] << UInt32(i * 2)
        }
        return UInt64(a) | UInt64(b) << 16 | UInt64(bits) << 32
    }

    private static func pack(_ c: SIMD4<Float>) -> UInt16 {
        let q = (simd_clamp(c, .zero, SIMD4(repeating: 255)) * SIMD4(31, 63, 31, 0) / 255).rounded(.toNearestOrAwayFromZero)
        return UInt16(q.x) << 11 | UInt16(q.y) << 5 | UInt16(q.z)
    }

    private static func unpack(_ c: UInt16) -> SIMD4<Float> { SIMD4(Float(c >> 11), Float(c >> 5 & 63), Float(c & 31), 0) * 255 / SIMD4(31, 63, 31, 1) }
}
