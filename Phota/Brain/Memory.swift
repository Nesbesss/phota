import Accelerate
import Foundation

/// Everything the brain has seen, by what's in the files. It's kept between launches, so every photo is studied only once.
nonisolated final class Memory: Sendable {
    /// What's kept for one photo or video.
    struct Note: Sendable {
        var print: Print
        /// How long a video is. 0 for a photo.
        var seconds: Float = 0
    }

    private static let size = Print.count + 8
    private let file = RecordFile(name: "prints-1", size: Memory.size)
    /// How beautiful a photo is, for the few that were judged.
    private let looks = RecordFile(name: "beauty-1", size: 4)

    func has(_ key: Key) -> Bool { file.has(key) }

    func add(_ key: Key, _ note: Note) {
        var record = note.print.numbers.withUnsafeBytes { Data($0) }
        withUnsafeBytes(of: note.print.step) { record.append(contentsOf: $0) }
        withUnsafeBytes(of: note.seconds) { record.append(contentsOf: $0) }
        file.add(key, record)
    }

    func seconds(_ key: Key) -> Double { file[key].map { Double($0.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: Print.count + 4, as: Float.self) }) } ?? 0 }

    func beauty(_ key: Key) -> Float? { looks[key].map { $0.withUnsafeBytes { $0.loadUnaligned(as: Float.self) } } }
    func judge(_ key: Key, _ beauty: Float) { looks.add(key, withUnsafeBytes(of: beauty) { Data($0) }) }

    func save() { file.flush(); looks.flush() }

    /// How close each of these is to each question, from -1 to 1. Ones it hasn't seen get -1.
    /// The answer has one row for every key, with a number for every question.
    func compare(_ keys: [Key], with questions: [[Float]]) -> [Float] {
        let many = questions.count, flat = questions.flatMap { $0 }
        guard many > 0 else { return [] }
        return [Float](unsafeUninitializedCapacity: keys.count * many) { out, n in
            nonisolated(unsafe) let out = out
            let share = 512
            DispatchQueue.concurrentPerform(iterations: (keys.count + share - 1) / share) { part in
                let from = part * share, to = min(keys.count, from + share)
                var numbers = [Float](repeating: 0, count: Print.count)
                file.read(keys[from..<to]) { i, record in
                    let row = out.baseAddress! + (from + i) * many
                    guard let record else { for q in 0..<many { (row + q).initialize(to: -1) }; return }
                    vDSP_vflt8(record.assumingMemoryBound(to: Int8.self), 1, &numbers, 1, vDSP_Length(Print.count))
                    let step = record.loadUnaligned(fromByteOffset: Print.count, as: Float.self)
                    flat.withUnsafeBufferPointer { flat in
                        for q in 0..<many {
                            var sum: Float = 0
                            vDSP_dotpr(numbers, 1, flat.baseAddress! + q * Print.count, 1, &sum, vDSP_Length(Print.count))
                            (row + q).initialize(to: sum * step)
                        }
                    }
                }
            }
            n = keys.count * many
        }
    }
}
