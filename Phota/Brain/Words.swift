import Accelerate
import Foundation

/// The words the brain knows, 183,000 pieces of them in any language, and what each one means to it (768 numbers).
/// It all stays in the file: a question only touches the few pieces it's made of. See Brain/make for how the file is made.
nonisolated final class Words: Sendable {
    /// The brain always reads 64 pieces. After the end of a question there are only blanks.
    static let length = 64, size = 768

    private let data: Data
    private let count: Int, coarse: Int
    // Where each part of the file starts.
    private let ends, ranks, text, turn, middle, spread, levels, rows, row: Int

    init?(_ url: URL) {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped), data.count > 16, data.prefix(4) == Data("WORD".utf8) else { return nil }
        func number(_ at: Int) -> Int { data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: at, as: UInt32.self)) } }
        self.data = data
        count = number(4); coarse = number(12)
        let size = Words.size, fine = size - coarse
        ends = 16
        ranks = ends + (count + 1) * 4
        text = ranks + count * 4
        turn = (text + number(8) + 15) & ~15
        middle = turn + size * size * 4
        spread = middle + size * 4
        levels = spread + fine * 4
        rows = levels + 16 * 4
        row = 8 + coarse + fine / 2
        guard data.count == rows + count * row else { return nil }
    }

    // MARK: From text to pieces

    /// Cuts a question into pieces: it starts with single letters and keeps joining the two neighbours that belong together most.
    func pieces(_ question: String) -> [Int] {
        data.withUnsafeBytes { file in
            let line = question.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: "\u{2581}")
            var parts: [(bytes: [UInt8], piece: Int)] = []
            for letter in line.unicodeScalars {
                let bytes = Array(String(letter).utf8)
                if let n = find(bytes, file) { parts.append((bytes, n)) } else { parts += bytes.map { ([0xFF, $0], find([0xFF, $0], file)!) } }
            }
            var pairs = parts.indices.dropLast().map { join(parts[$0].bytes, parts[$0 + 1].bytes, file) }
            while let best = pairs.indices.filter({ pairs[$0] != nil }).min(by: { pairs[$0]!.rank < pairs[$1]!.rank }) {
                parts[best] = (parts[best].bytes + parts[best + 1].bytes, pairs[best]!.piece)
                parts.remove(at: best + 1); pairs.remove(at: best)
                if best > 0 { pairs[best - 1] = join(parts[best - 1].bytes, parts[best].bytes, file) }
                if best < pairs.count { pairs[best] = join(parts[best].bytes, parts[best + 1].bytes, file) }
            }
            let blank = find([0xFE, 0], file)!, end = find([0xFE, 1], file)!
            let all = parts.prefix(Words.length - 1).map(\.piece) + [end]
            return all + Array(repeating: blank, count: Words.length - all.count)
        }
    }

    /// The numbers the makers of the model gave to these pieces. Only used to check that both cut words the same way.
    func ranks(_ pieces: [Int]) -> [Int] { data.withUnsafeBytes { file in pieces.map { Int(file.loadUnaligned(fromByteOffset: ranks + $0 * 4, as: UInt32.self)) } } }

    private func join(_ a: [UInt8], _ b: [UInt8], _ file: UnsafeRawBufferPointer) -> (piece: Int, rank: UInt32)? {
        guard a[0] != 0xFF, b[0] != 0xFF, let n = find(a + b, file) else { return nil }
        return (n, file.loadUnaligned(fromByteOffset: ranks + n * 4, as: UInt32.self))
    }

    /// The pieces are sorted, so it takes 18 looks to find one.
    private func find(_ bytes: [UInt8], _ file: UnsafeRawBufferPointer) -> Int? {
        var low = 0, high = count
        while low < high {
            let n = (low + high) / 2
            let from = Int(file.loadUnaligned(fromByteOffset: ends + n * 4, as: UInt32.self)), to = Int(file.loadUnaligned(fromByteOffset: ends + n * 4 + 4, as: UInt32.self))
            let order = memcmp(file.baseAddress! + text + from, bytes, min(to - from, bytes.count))
            if order == 0, to - from == bytes.count { return n }
            if order < 0 || (order == 0 && to - from < bytes.count) { low = n + 1 } else { high = n }
        }
        return nil
    }

    // MARK: From pieces to meaning

    /// Unpacks what these pieces mean: 768 numbers each. The first ones matter most and take a byte, the others half a byte.
    func meaning(_ pieces: [Int]) -> [Float] {
        let size = Words.size, coarse = coarse, fine = size - coarse
        var flat = [Float](repeating: 0, count: pieces.count * size)
        return data.withUnsafeBytes { file in
            func floats(_ at: Int, _ n: Int) -> UnsafeBufferPointer<Float> { UnsafeBufferPointer(start: (file.baseAddress! + at).assumingMemoryBound(to: Float.self), count: n) }
            let spread = floats(self.spread, fine), levels = floats(self.levels, 16), middle = floats(self.middle, size)
            for (i, piece) in pieces.enumerated() {
                let from = file.baseAddress! + rows + piece * row
                let a = from.loadUnaligned(as: Float.self), b = from.loadUnaligned(fromByteOffset: 4, as: Float.self)
                for k in 0..<coarse { flat[i * size + k] = Float(from.load(fromByteOffset: 8 + k, as: Int8.self)) * a }
                for k in 0..<fine {
                    let two = from.load(fromByteOffset: 8 + coarse + k / 2, as: UInt8.self)
                    flat[i * size + coarse + k] = levels[Int(k & 1 == 0 ? two & 15 : two >> 4)] * b * spread[k]
                }
            }
            // They were turned so that the ones that matter come first. Turn them back.
            var out = [Float](repeating: 0, count: flat.count)
            vDSP_mmul(flat, 1, floats(turn, size * size).baseAddress!, 1, &out, 1, vDSP_Length(pieces.count), vDSP_Length(size), vDSP_Length(size))
            for i in pieces.indices { for k in 0..<size { out[i * size + k] += middle[k] } }
            return out
        }
    }
}
