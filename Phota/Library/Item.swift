import CryptoKit
import Foundation

/// One picture or video found on the Mac.
nonisolated struct Item: Codable, Sendable {
    enum Place: Codable, Sendable {
        case file(String)
        /// An index into the Photos library's fetch result.
        case asset(Int)
    }

    var place: Place
    var name: String
    /// Seconds since 2001.
    var date: Double
    var width: Int32
    var height: Int32
    /// More than 1 when a whole run of animation frames is folded into this one tile.
    var frames: Int32 = 1
    /// How many times exactly this file is on the Mac.
    var copies: Int32 = 1
    /// How many folders deep it is.
    var depth: Int32 = 0
    var isVideo: Bool
    var isScreenshot = false
    var key: Key

    var aspect: Float { height > 0 && width > 0 ? min(12, max(1 / 12, Float(width) / Float(height))) : (isVideo ? 16 / 9 : 1) }

    var path: String? { if case .file(let p) = place { p } else { nil } }
}

/// A fingerprint of what's in a file: its name and its exact size. Copies in different folders share one, so they share
/// a tile, and a photo keeps its place in the caches when you move it.
nonisolated struct Key: Hashable, Codable, Sendable {
    var a: UInt64 = 0, b: UInt64 = 0

    init(_ text: String) {
        Insecure.MD5.hash(data: Data(text.utf8)).withUnsafeBytes {
            a = $0.loadUnaligned(as: UInt64.self)
            b = $0.loadUnaligned(fromByteOffset: 8, as: UInt64.self)
        }
    }

    init(a: UInt64, b: UInt64) { self.a = a; self.b = b }
}
