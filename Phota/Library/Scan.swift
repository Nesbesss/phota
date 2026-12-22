import Foundation
import ImageIO
import Synchronization
import UniformTypeIdentifiers

/// Walks the home folder and finds every picture and video in it. Fast enough to feel like a game:
/// half a million files take a few seconds, on background threads, and results stream out as they come.
nonisolated final class Scan: Sendable {
    static let pictures: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tif", "tiff", "bmp", "avif", "jxl", "psd",
        "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2", "pef", "srw",
    ]
    static let videos: Set<String> = ["mov", "mp4", "m4v"]
    /// Folders full of pictures nobody took: code dependencies and build leftovers.
    private static let skipped: Set<String> = ["node_modules", "bower_components", "Pods", "Carthage", "DerivedData", "__pycache__", "site-packages", "venv"]
    /// Skipped only at the top of the home folder: app data and the music library.
    private static let skippedAtHome: Set<String> = ["Library", "Music"]
    /// Icons and other scraps are smaller than this, in pixels.
    private static let smallestSide: Int32 = 120, smallestLength: Int32 = 240, smallestFile = 3000

    /// `open` is how much work is left. All work can add more work, so it's over when that reaches zero.
    private struct Progress { var found: [Item] = []; var open = 0; var isDone: Bool { open == 0 } }

    private let progress = Mutex(Progress())
    private let packages = Mutex<[String: Bool]>([:])
    private let queue = OperationQueue()
    private let heads: RecordFile

    init(heads: RecordFile, quietly: Bool) {
        self.heads = heads
        queue.maxConcurrentOperationCount = max(4, ProcessInfo.processInfo.activeProcessorCount - 2)
        queue.qualityOfService = quietly ? .utility : .userInitiated
    }

    func start(_ roots: [String]) {
        later { for root in roots { self.later { self.walk(root, isHome: root == NSHomeDirectory()) } } }
    }

    private func later(_ work: @escaping @Sendable () -> Void) {
        progress.withLock { $0.open += 1 }
        queue.addOperation { work(); self.progress.withLock { $0.open -= 1 } }
    }

    func cancel() { queue.cancelAllOperations() }

    /// What has turned up since the last call.
    func take() -> (items: [Item], isDone: Bool) {
        progress.withLock { p in defer { p.found = [] }; return (p.found, p.isDone) }
    }

    private func add(_ items: [Item]) {
        guard !items.isEmpty else { return }
        progress.withLock { $0.found += items }
    }

    // MARK: Walking

    private struct Entry { var name: String, stem: Substring, type: String; var size: Int, born: Double, changed: Double }

    private func walk(_ folder: String, isHome: Bool = false) {
        guard let dir = opendir(folder) else { return }
        defer { closedir(dir) }
        var entries: [Entry] = []
        while let e = readdir(dir) {
            guard e.pointee.d_name.0 != 46 else { continue } // hidden
            let name = withUnsafePointer(to: &e.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(e.pointee.d_namlen) + 1) { String(cString: $0) } }
            let dot = name.lastIndex(of: ".")
            let type = dot.map { name[name.index(after: $0)...].lowercased() } ?? ""
            if e.pointee.d_type == DT_DIR {
                if Scan.skipped.contains(name) || (isHome && Scan.skippedAtHome.contains(name)) || (dot != nil && isPackage(type)) { continue }
                later { self.walk(folder + "/" + name) }
            } else if e.pointee.d_type == DT_REG, Scan.pictures.contains(type) || Scan.videos.contains(type) {
                var s = stat()
                guard lstat(folder + "/" + name, &s) == 0, s.st_size >= Scan.smallestFile else { continue }
                // Files that only live in iCloud would have to be downloaded to be seen. Leave them be.
                guard s.st_flags & UInt32(SF_DATALESS) == 0 else { continue }
                let born = Double(s.st_birthtimespec.tv_sec), changed = Double(s.st_mtimespec.tv_sec)
                entries.append(Entry(name: name, stem: name[..<dot!], type: type, size: Int(s.st_size), born: born, changed: changed))
            }
        }
        guard !entries.isEmpty else { return }
        let (loose, runs) = Scan.runs(entries)
        for at in stride(from: 0, to: loose.count, by: 64) {
            let part = Array(loose[at..<min(at + 64, loose.count)])
            later { self.add(part.compactMap { self.item(folder, $0) }) }
        }
        for run in runs { later { self.add(self.fold(folder, run)) } }
    }

    private func isPackage(_ type: String) -> Bool {
        packages.withLock { known in
            if let answer = known[type] { return answer }
            let kind = UTType(filenameExtension: type, conformingTo: .directory)
            let answer = ["app", "photoslibrary", "lrdata", "xcarchive"].contains(type) || (kind.map { !$0.isDynamic && ($0.conforms(to: .package) || $0.conforms(to: .bundle)) } ?? false)
            known[type] = answer
            return answer
        }
    }

    private func item(_ folder: String, _ e: Entry) -> Item? {
        let path = folder + "/" + e.name
        // Formats without compression keep the same size when you edit them, so for those the date counts too.
        let key = Key("\(e.name)|\(e.size)" + (["bmp", "tif", "tiff", "psd", "dng"].contains(e.type) ? "|\(e.changed)" : ""))
        // The older of the two dates is when it was made. Dates from before digital photos are broken clocks.
        let made = e.changed > 500_000_000 ? min(e.born, e.changed) : e.born
        var item = Item(place: .file(path), name: e.name, date: made - Date.timeIntervalBetween1970AndReferenceDate, width: 0, height: 0,
                        isVideo: Scan.videos.contains(e.type), isScreenshot: e.type == "png" && Scan.isScreenshot(path, e.name), key: key)
        item.depth = Int32(folder.utf8.count { $0 == 47 })
        if item.isVideo { return item }
        guard let head = head(path, key), min(head.width, head.height) >= Scan.smallestSide, max(head.width, head.height) >= Scan.smallestLength else { return nil }
        item.width = head.width
        item.height = head.height
        if head.taken != 0 { item.date = head.taken }
        return item
    }

    /// macOS marks its own screenshots, in every language. Others go by their name.
    private static func isScreenshot(_ path: String, _ name: String) -> Bool {
        ["Screenshot", "Screen Shot", "CleanShot"].contains(where: name.hasPrefix) || getxattr(path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) > 0
    }

    // MARK: Headers

    private struct Head { var width: Int32 = 0, height: Int32 = 0; var taken = 0.0 }

    /// The size and the date from the first few bytes of a picture, remembered for next time.
    private func head(_ path: String, _ key: Key) -> Head? {
        if let saved = heads[key] { return saved.withUnsafeBytes { $0.loadUnaligned(as: Head.self) } }
        guard let source = CGImageSourceCreateWithURL(URL(filePath: path) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        let turned = (info[kCGImagePropertyOrientation] as? Int ?? 1) > 4
        var head = Head(width: Int32(clamping: turned ? h : w), height: Int32(clamping: turned ? w : h))
        if let exif = info[kCGImagePropertyExifDictionary] as? [CFString: Any], let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            head.taken = Scan.date(text) ?? 0
        }
        heads.add(key, withUnsafeBytes(of: head) { Data($0) })
        return head
    }

    static let headSize = MemoryLayout<Head>.size

    /// "2026:12:14 18:32:10", in local time.
    static func date(_ text: String) -> Double? {
        let n = text.split { !$0.isNumber }.compactMap { Int32($0) }
        guard n.count >= 6, n[0] > 1980, (1...12).contains(n[1]), (1...31).contains(n[2]) else { return nil }
        var t = tm(tm_sec: n[5], tm_min: n[4], tm_hour: n[3], tm_mday: n[2], tm_mon: n[1] - 1, tm_year: n[0] - 1900, tm_wday: 0, tm_yday: 0, tm_isdst: -1, tm_gmtoff: 0, tm_zone: nil)
        let s = mktime(&t)
        return s == -1 ? nil : Double(s) - Date.timeIntervalBetween1970AndReferenceDate
    }

    // MARK: Animation frames

    /// Files that count up in one folder (shot_0001, shot_0002…) might be one animation.
    private static func runs(_ entries: [Entry]) -> (loose: [Entry], runs: [[Entry]]) {
        guard entries.count >= 24 else { return (entries, []) }
        var groups: [String: [(number: Int, entry: Entry)]] = [:]
        var loose: [Entry] = []
        for e in entries {
            guard !videos.contains(e.type), let end = e.stem.lastIndex(where: \.isNumber) else { loose.append(e); continue }
            let start = e.stem[...end].lastIndex { !$0.isNumber }.map { e.stem.index(after: $0) } ?? e.stem.startIndex
            guard let number = Int(e.stem[start...end]) else { loose.append(e); continue }
            groups["\(e.stem[..<start])#\(e.stem[e.stem.index(after: end)...]).\(e.type)", default: []].append((number, e))
        }
        var runs: [[Entry]] = []
        for group in groups.values {
            let sorted = group.sorted { $0.number < $1.number }
            if sorted.count >= 24, sorted.last!.number - sorted[0].number < sorted.count * 2 { runs.append(sorted.map(\.entry)) } else { loose += group.map(\.entry) }
        }
        return (loose, runs)
    }

    /// Numbered files are only folded if neighbours really look like frames of one animation. A camera
    /// roll (IMG_0001, IMG_0002…) or a batch of different pictures stays as separate tiles.
    private func fold(_ folder: String, _ run: [Entry]) -> [Item] {
        let middle = run[run.count / 2]
        let alike = [run.count / 4, run.count / 2, run.count * 3 / 4].filter { at in
            guard let a = Scan.sample(folder + "/" + run[at].name), let b = Scan.sample(folder + "/" + run[at + 1].name) else { return false }
            return zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } < a.count * 9
        }.count
        guard alike >= 2, var item = item(folder, middle), heads[item.key].map({ $0.withUnsafeBytes { $0.loadUnaligned(as: Head.self) }.taken == 0 }) ?? true else {
            for at in stride(from: 64, to: run.count, by: 64) {
                let part = Array(run[at..<min(at + 64, run.count)])
                later { self.add(part.compactMap { self.item(folder, $0) }) }
            }
            return run.prefix(64).compactMap { self.item(folder, $0) }
        }
        item.frames = Int32(run.count)
        return [item]
    }

    /// A 16 by 16 grey miniature.
    private static func sample(_ path: String) -> [UInt8]? {
        guard let source = CGImageSourceCreateWithURL(URL(filePath: path) as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 32] as CFDictionary)
        else { return nil }
        var out = [UInt8](repeating: 0, count: 256)
        out.withUnsafeMutableBytes { bytes in
            let ctx = CGContext(data: bytes.baseAddress, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            ctx?.interpolationQuality = .medium
            ctx?.draw(image, in: CGRect(x: 0, y: 0, width: 16, height: 16))
        }
        return out
    }
}
