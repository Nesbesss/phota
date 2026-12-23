import CoreGraphics
import CryptoKit
import Foundation

/// Finds what you probably don't need: the same photo twice, and photos that are only a blur. It only looks where photos of
/// yours are, never in projects or apps, and it only points at them. What happens to them is up to you.
nonisolated struct Doubles: Sendable {
    enum Reason: Equatable, Sendable { case copy(String), smaller(String), blurry }
    struct Find: Sendable { var item: Item, number: Int?, reason: Reason, size: Int }

    let home: String, items: [(number: Int, item: Item)], photos: PhotosLibrary
    /// How sharp a photo is, for the ones it has looked at before.
    let known: RecordFile

    static let places = ["Pictures", "Desktop", "Downloads", "Movies"]

    /// Whether a file lies in a place like that, and not in the middle of something that belongs together.
    static func mayGo(_ path: String, home: String, projects: inout [String: Bool]) -> Bool {
        guard let place = places.first(where: { path.hasPrefix(home + "/" + $0 + "/") }) else { return false }
        let base = home + "/" + place
        var folder = (path as NSString).deletingLastPathComponent, isFine = true, seen: [String] = []
        while folder.count > base.count {
            if let old = projects[folder] { isFine = old; break }
            seen.append(folder)
            let name = (folder as NSString).lastPathComponent
            // A folder that's really one thing: a photo library, an app, a project.
            if name.hasPrefix(".") || !(name as NSString).pathExtension.isEmpty && ["app", "photoslibrary", "photolibrary", "aplibrary", "lrdata", "lrlibrary", "bundle", "xcassets", "imovielibrary", "fcpbundle", "theater", "key", "pages", "numbers", "framework", "playground", "xcodeproj", "cocatalog"].contains((name as NSString).pathExtension.lowercased()) || marks.contains(where: { FileManager.default.fileExists(atPath: folder + "/" + $0) }) { isFine = false; break }
            folder = (folder as NSString).deletingLastPathComponent
        }
        for f in seen { projects[f] = isFine }
        return isFine
    }
    private static let marks = [".git", "package.json", "index.html", "Makefile", "Cargo.toml", "go.mod", "pyproject.toml", "requirements.txt", "Package.swift", "project.yml", "composer.json", "Gemfile", "pom.xml", "build.gradle", "CMakeLists.txt"]

    // MARK: Looking

    /// One that's kept, or that may go.
    private struct One: Sendable { var item: Item, number: Int?, size: Int, tiny: [SIMD3<Int16>] = [], hash: UInt64 = 0, spread: Float = 0
        var pixels: Int { Int(item.width) * Int(item.height) }
    }

    /// `tell` hears how far it is, 0 to 1.
    @concurrent func look(tell: @escaping @Sendable (Double) -> Void) async -> [Find] {
        var projects: [String: Bool] = [:]
        var all: [One] = items.compactMap { n, i in
            guard !i.isVideo, i.frames <= 1, min(i.width, i.height) >= 300 else { return nil }
            guard let path = i.path else { return One(item: i, number: n, size: 0) }
            guard Doubles.mayGo(path, home: home, projects: &projects) else { return nil }
            return One(item: i, number: n, size: Doubles.size(path))
        }
        var finds = exact(all, &projects)
        tell(0.05)

        // Small versions of everything, to see which ones look the same. And how sharp they are, while it's at it.
        let count = all.count, done = Counter()
        let looks: [(tiny: [SIMD3<Int16>], hash: UInt64, spread: Float, sharp: Float)?] = await withTaskGroup(of: [(Int, (tiny: [SIMD3<Int16>], hash: UInt64, spread: Float, sharp: Float)?)].self) { group in
            let hands = max(2, ProcessInfo.processInfo.activeProcessorCount - 2), next = Counter(), list = all
            for _ in 0..<hands { group.addTask {
                var out: [(Int, (tiny: [SIMD3<Int16>], hash: UInt64, spread: Float, sharp: Float)?)] = []
                while !Task.isCancelled {
                    let n = next.up() - 1
                    guard n < count else { break }
                    out.append((n, autoreleasepool { study(list[n].item) }))
                    let d = done.up()
                    if d % 24 == 0 { tell(0.05 + 0.85 * Double(d) / Double(max(1, count))) }
                }
                return out
            } }
            var all = [(tiny: [SIMD3<Int16>], hash: UInt64, spread: Float, sharp: Float)?](repeating: nil, count: count)
            for await part in group { for (n, l) in part { all[n] = l } }
            return all
        }
        known.flush()
        guard !Task.isCancelled else { return [] }
        for n in all.indices { if let l = looks[n] { all[n].tiny = l.tiny; all[n].hash = l.hash; all[n].spread = l.spread } }

        // Same picture, other file. The best one stays.
        let early = Dictionary(finds.enumerated().compactMap { n, f in f.item.path.map { ($0, n) } }, uniquingKeysWith: { a, _ in a })
        var gone: Set<Int> = [], groups: [UInt64: [Int]] = [:]
        // A copy with another name has a tile of its own already.
        for n in all.indices { if let f = all[n].item.path.flatMap({ early[$0] }) { gone.insert(n); finds[f].item = all[n].item; finds[f].number = all[n].number } }
        for n in all.indices where all[n].spread > 9 { for band in 0..<4 { groups[UInt64(band) << 16 | all[n].hash >> UInt64(band * 16) & 0xFFFF, default: []].append(n) } }
        var pairs: Set<SIMD2<Int32>> = []
        for g in groups.values where g.count > 1 && g.count < 400 {
            for a in g.indices { for b in g.indices where b > a {
                let x = min(g[a], g[b]), y = max(g[a], g[b])
                guard (all[x].hash ^ all[y].hash).nonzeroBitCount <= 3, abs(all[x].item.aspect / all[y].item.aspect - 1) < 0.02, Doubles.away(all[x].tiny, all[y].tiny) < 5 else { continue }
                pairs.insert(SIMD2(Int32(x), Int32(y)))
            } }
        }
        for p in pairs.sorted(by: { ($0.x, $0.y) < ($1.x, $1.y) }) {
            let (x, y) = (Int(p.x), Int(p.y))
            guard !gone.contains(x), !gone.contains(y), isSame(all[x].item, all[y].item) else { continue }
            let (stays, goes) = isBetter(all[x], all[y]) ? (x, y) : (y, x)
            gone.insert(goes)
            finds.append(Find(item: all[goes].item, number: all[goes].number, reason: all[goes].pixels < all[stays].pixels * 9 / 10 ? .smaller(Doubles.name(all[stays].item)) : .copy(Doubles.name(all[stays].item)), size: all[goes].size))
        }
        tell(0.97)

        // Only a blur. When in doubt, it stays.
        for n in all.indices where !gone.contains(n) { if let l = looks[n], l.sharp >= 0, l.sharp < Doubles.blur { finds.append(Find(item: all[n].item, number: all[n].number, reason: .blurry, size: all[n].size)) } }
        tell(1)
        return finds
    }

    /// Exactly the same file, somewhere else. On the wall those are one tile, so it looks for them itself.
    private func exact(_ all: [One], _ projects: inout [String: Bool]) -> [Find] {
        var bySize: [Int: [String]] = [:]
        for place in Doubles.places {
            guard let walk = FileManager.default.enumerator(at: URL(filePath: home + "/" + place), includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let u as URL in walk where Scan.pictures.contains(u.pathExtension.lowercased()) {
                guard let v = try? u.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), v.isRegularFile == true, let s = v.fileSize, s > 3000 else { continue }
                bySize[s, default: []].append(u.path)
            }
        }
        let wall = Dictionary(all.compactMap { o in o.item.path.map { ($0, o) } }, uniquingKeysWith: { a, _ in a })
        var finds: [Find] = []
        for (size, paths) in bySize where paths.count > 1 {
            var same: [String: [String]] = [:]
            for p in paths where Doubles.mayGo(p, home: home, projects: &projects) { if let h = Doubles.sum(p) { same[h, default: []].append(p) } }
            for g in same.values where g.count > 1 {
                // The one that's on the wall stays. Otherwise the one in the best place.
                let order = g.sorted { ((wall[$0] == nil ? 1 : 0), Doubles.rank($0, home), $0.count, $0) < ((wall[$1] == nil ? 1 : 0), Doubles.rank($1, home), $1.count, $1) }
                guard let like = order.compactMap({ wall[$0] }).first?.item else { continue }
                for p in order.dropFirst() {
                    var i = like
                    i.place = .file(p); i.name = (p as NSString).lastPathComponent; i.copies = 1; i.key = Key("copy|" + p)
                    finds.append(Find(item: i, number: nil, reason: .copy(Doubles.name(like)), size: size))
                }
            }
        }
        return finds
    }

    private static func rank(_ path: String, _ home: String) -> Int { places.firstIndex { path.hasPrefix(home + "/" + $0 + "/") } ?? 9 }

    private func isBetter(_ a: One, _ b: One) -> Bool {
        if abs(a.pixels - b.pixels) > min(a.pixels, b.pixels) / 10 { return a.pixels > b.pixels }
        if (a.item.path == nil) != (b.item.path == nil) { return a.item.path == nil }
        if a.size != b.size { return a.size > b.size }
        return a.item.date <= b.item.date
    }

    static func name(_ i: Item) -> String { i.name.isEmpty ? "one in photos" : i.name.lowercased() }
    private static func size(_ path: String) -> Int { var s = stat(); return lstat(path, &s) == 0 ? Int(s.st_size) : 0 }
    private static func sum(_ path: String) -> String? {
        guard let f = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? f.close() }
        var h = SHA256()
        while let d = try? f.read(upToCount: 1 << 20), !d.isEmpty { h.update(data: d) }
        return h.finalize().description
    }

    // MARK: Studying one

    /// Below this, not a single part of the photo is sharp.
    static let blur: Float = 0.085

    private func study(_ i: Item) -> (tiny: [SIMD3<Int16>], hash: UInt64, spread: Float, sharp: Float)? {
        let old = known[i.key].map { $0.withUnsafeBytes { $0.loadUnaligned(as: Float.self) } }
        guard let image = Decode.image(i, longest: old == nil ? 640 : 160, photos: photos), image.width > 15, image.height > 15 else { return nil }
        let p = Decode.pixels(image, width: 16, height: 16), tiny = p.map { SIMD3<Int16>(Int16($0.x), Int16($0.y), Int16($0.z)) }
        let nine = Decode.pixels(image, width: 9, height: 8).map(Doubles.light)
        var hash: UInt64 = 0
        for y in 0..<8 { for x in 0..<8 where nine[y * 9 + x] > nine[y * 9 + x + 1] { hash |= 1 << UInt64(y * 8 + x) } }
        let l = p.map(Doubles.light), mean = l.reduce(0, +) / 256, spread = l.reduce(0) { $0 + abs($1 - mean) } / 256
        if let old { return (tiny, hash, spread, old) }
        // Drawings and screenshots are never a blur. And from the cloud you only get a small one, which says nothing.
        let isPhoto = !i.isScreenshot && (i.path == nil || ["jpg", "jpeg", "heic", "heif", "dng", "cr2", "cr3", "nef", "arw"].contains((i.path! as NSString).pathExtension.lowercased())) && min(i.width, i.height) >= 700 && max(image.width, image.height) >= 560
        let sharp = isPhoto ? Doubles.sharpness(image) : -1
        known.add(i.key, withUnsafeBytes(of: sharp) { Data($0) })
        return (tiny, hash, spread, sharp)
    }

    private static func light(_ p: SIMD4<UInt8>) -> Float { 0.3 * Float(p.x) + 0.59 * Float(p.y) + 0.11 * Float(p.z) }
    private static func away(_ a: [SIMD3<Int16>], _ b: [SIMD3<Int16>]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        var sum = 0
        for n in a.indices { let d = a[n] &- b[n]; sum += Int(abs(d.x)) + Int(abs(d.y)) + Int(abs(d.z)) }
        return Float(sum) / Float(a.count * 3)
    }

    /// How sharp the sharpest parts are: how much an edge changes from one dot to the next, compared to how much it changes at all.
    /// A portrait with a soft background has sharp eyes, so that's fine.
    static func sharpness(_ image: CGImage) -> Float {
        let k = 512 / Double(max(image.width, image.height)), w = max(32, Int(Double(image.width) * k)), h = max(32, Int(Double(image.height) * k))
        let l = Decode.pixels(image, width: w, height: h).map(light), side = 32
        var all: [Float] = []
        for ty in 0..<(h / side) { for tx in 0..<(w / side) {
            var low = Float.infinity, high = -Float.infinity, sum: Float = 0, n: Float = 0
            for y in 1..<(side - 1) { for x in 1..<(side - 1) {
                let i = (ty * side + y) * w + tx * side + x, c = l[i]
                low = min(low, c); high = max(high, c)
                let e = abs(4 * c - l[i - 1] - l[i + 1] - l[i - w] - l[i + w])
                // Only the strongest edges in this part count.
                sum += e * e; n += 1
            } }
            // Without contrast there's nothing to be sharp.
            if high - low > 24 { all.append((sum / n).squareRoot() / (high - low)) }
        } }
        // Fog, a night sky, a wall: it can't tell.
        guard all.count >= 6 else { return -1 }
        all.sort()
        return all[all.count - 1 - all.count / 12]
    }

    /// Really the same picture, looked at up close. Two pages of text look alike from far away.
    private func isSame(_ a: Item, _ b: Item) -> Bool {
        guard let x = Decode.image(a, longest: 480, photos: photos), let y = Decode.image(b, longest: 480, photos: photos) else { return false }
        let side = 128, p = Decode.pixels(x, width: side, height: side).map(Doubles.light), q = Decode.pixels(y, width: side, height: side).map(Doubles.light)
        // The same photo saved lighter is still the same photo, up to a point.
        let shift = zip(p, q).reduce(Float(0)) { $0 + $1.0 - $1.1 } / Float(p.count)
        guard abs(shift) < 6 else { return false }
        var worst: Float = 0, sum: Float = 0
        for ty in 0..<16 { for tx in 0..<16 {
            var part: Float = 0
            for y in 0..<8 { for x in 0..<8 { let n = (ty * 8 + y) * side + tx * 8 + x; part += abs(p[n] - q[n] - shift) } }
            part /= 64; sum += part; worst = max(worst, part)
        } }
        return sum / 256 < 3.2 && worst < 13
    }

    private final class Counter: @unchecked Sendable { private let lock = NSLock(); private var n = 0; func up() -> Int { lock.withLock { n += 1; return n } } }
}
