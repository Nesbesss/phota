import Foundation
import Synchronization

/// A tiny append-only cache: fixed-size records, found by key. It lives in Library/Caches, so it is safe to throw away.
nonisolated final class RecordFile: Sendable {
    private struct State {
        var map = Data()
        var index: [Key: Int] = [:]
        var fresh: [Key: Data] = [:]
        var pending = Data()
    }

    /// Where Phota keeps what it can always make again.
    static let folder: URL = {
        var folder = URL.cachesDirectory.appending(path: Bundle.main.bundleIdentifier ?? "Phota", directoryHint: .isDirectory)
        #if DEBUG
        if let other = UserDefaults.standard.string(forKey: "cache") { folder = URL(filePath: other, directoryHint: .isDirectory) }
        #endif
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    private let state = Mutex(State())
    private let url: URL
    private let size: Int
    private let writer = DispatchQueue(label: "phota.cache", qos: .utility)

    init(name: String, size: Int) {
        self.size = size
        url = RecordFile.folder.appending(path: name)
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return }
        let stride = size + 16
        state.withLock { s in
            s.index.reserveCapacity(data.count / stride)
            data.withUnsafeBytes { raw in
                for at in Swift.stride(from: 0, to: raw.count - raw.count % stride, by: stride) {
                    s.index[Key(a: raw.loadUnaligned(fromByteOffset: at, as: UInt64.self), b: raw.loadUnaligned(fromByteOffset: at + 8, as: UInt64.self))] = at + 16
                }
            }
            s.map = data
        }
    }

    subscript(key: Key) -> Data? {
        state.withLock { s in s.fresh[key] ?? s.index[key].map { s.map.subdata(in: $0..<($0 + size)) } }
    }

    func has(_ key: Key) -> Bool { state.withLock { $0.fresh[key] != nil || $0.index[key] != nil } }

    /// Reads many at once, without copying them. Gives you nil for the ones it doesn't have.
    func read(_ keys: ArraySlice<Key>, _ body: (_ n: Int, _ record: UnsafeRawPointer?) -> Void) {
        // The map never changes, and what's fresh is copied here, so the lock isn't needed while reading.
        let (map, places) = state.withLock { s in (s.map, keys.map { k in (fresh: s.fresh[k], at: s.index[k]) }) }
        map.withUnsafeBytes { all in
            for (n, p) in places.enumerated() {
                if let fresh = p.fresh { fresh.withUnsafeBytes { body(n, $0.baseAddress) } } else { body(n, p.at.map { all.baseAddress! + $0 }) }
            }
        }
    }

    func add(_ key: Key, _ record: Data) {
        precondition(record.count == size)
        let full = state.withLock { s -> Data? in
            s.fresh[key] = record
            withUnsafeBytes(of: key.a) { s.pending.append(contentsOf: $0) }
            withUnsafeBytes(of: key.b) { s.pending.append(contentsOf: $0) }
            s.pending.append(record)
            guard s.pending.count > 512 * 1024 else { return nil }
            defer { s.pending = Data() }
            return s.pending
        }
        if let full { write(full) }
    }

    func flush() {
        let rest = state.withLock { s in defer { s.pending = Data() }; return s.pending }
        if !rest.isEmpty { write(rest) }
        writer.sync {}
    }

    private func write(_ data: Data) {
        writer.async { [url] in
            if let handle = try? FileHandle(forWritingTo: url) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
    }
}
