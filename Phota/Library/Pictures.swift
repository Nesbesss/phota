import CoreGraphics
import Foundation
import Metal

/// Reads pictures on background threads, squeezes them, and puts them on the graphics card.
/// Every item has a small one (64 pixels) that stays. Bigger ones are only there while you look at them.
/// A picture that is open anyway is shown to the brain right away, so every file is only read once.
nonisolated final class Pictures: @unchecked Sendable {
    enum Size: Int { case small = 64, medium = 256, large = 512 }

    struct Job { var item: Int, source: Item, size = Size.small, slice = 0, isStudy = false }
    struct Result { var item: Int, size: Size, slice: Int, isThere: Bool; var aspect: Float = 1, average: UInt32 = 0, ink = 0 }
    /// An item the brain has looked at. There's no print if the file couldn't be opened.
    struct Studied { var item: Int, print: Print? }

    /// `edition` goes up when pictures are made in a better way.
    private struct Note { var average: UInt32, ink: UInt32, aspect: Float, edition: UInt32 = 1 }

    let medium: MTLTexture, large: MTLTexture
    /// Sheets of 4096 small pictures.
    private(set) var sheets: [MTLTexture] = []
    private let device: MTLDevice
    private let photos: PhotosLibrary
    private let saved = RecordFile(name: "small-1", size: Squeezed.size(64) + MemoryLayout<Note>.size)
    let brain: Brain, memory = Memory()

    // Everything below is guarded by the lock.
    private let lock = NSCondition()
    private var soon: [Job] = [], later: [Job] = [], next = 0
    private var results: [Result] = [], studies: [Studied] = []
    private var patient = false, onLater = 0

    init(device: MTLDevice, photos: PhotosLibrary, brain: Brain) {
        self.device = device
        self.photos = photos
        self.brain = brain
        func stack(_ side: Int, _ count: Int) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bc1_rgba, width: side, height: side, mipmapped: true)
            d.textureType = .type2DArray; d.arrayLength = count; d.mipmapLevelCount = side.trailingZeroBitCount - 1; d.usage = .shaderRead; d.storageMode = .shared
            return device.makeTexture(descriptor: d)!
        }
        medium = stack(256, 1024)
        large = stack(512, 192)
        for i in 0..<max(4, ProcessInfo.processInfo.activeProcessorCount - 2) {
            let thread = Thread { [self] in while true { let (job, isLater) = take(); autoreleasepool { work(job) }; if isLater { lock.withLock { onLater -= 1 } } } }
            thread.name = "phota.pictures.\(i)"
            thread.qualityOfService = .userInitiated
            thread.stackSize = 4 << 20
            thread.start()
        }
    }

    /// Call this before asking for pictures: makes room for this many items.
    @MainActor func reserve(_ count: Int) {
        while sheets.count * 4096 < min(count, 32 * 4096) {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bc1_rgba, width: 4096, height: 4096, mipmapped: true)
            d.mipmapLevelCount = 5; d.usage = .shaderRead; d.storageMode = .shared
            let sheet = device.makeTexture(descriptor: d)!
            lock.withLock { sheets.append(sheet) }
        }
    }

    /// Asks for bigger pictures, or for small ones that can't wait.
    func fetch(_ jobs: [Job]) { guard !jobs.isEmpty else { return }; lock.withLock { soon += jobs; lock.broadcast() } }

    /// The small pictures of everything, in the order they should appear. Replaces the previous list.
    func fetchLater(_ jobs: [Job]) { lock.withLock { later = jobs; next = 0; lock.broadcast() } }

    /// While the scan runs it goes first, and only one thread gets a head start on the small pictures.
    func wait(_ patient: Bool) { lock.withLock { self.patient = patient; lock.broadcast() } }

    /// Every small picture has been read, or couldn't be.
    var isDone: Bool { lock.withLock { next >= later.count && onLater == 0 && results.isEmpty } }

    func finished() -> [Result] { lock.withLock { defer { results = [] }; return results } }
    /// What the brain has looked at since the last call.
    func studied() -> [Studied] { lock.withLock { defer { studies = [] }; return studies } }
    /// Whether its small picture has been read before, so it's there in no time.
    func isSaved(_ key: Key) -> Bool { saved.has(key) }
    func save() { saved.flush(); memory.save() }

    private func take() -> (job: Job, isLater: Bool) {
        lock.lock()
        defer { lock.unlock() }
        while true {
            if !soon.isEmpty { return (soon.removeFirst(), false) }
            if next < later.count, !patient || onLater < 1 { next += 1; onLater += 1; return (later[next - 1], true) }
            lock.wait()
        }
    }

    private func work(_ job: Job) {
        let side = job.size.rawValue, isStudy = job.isStudy && !memory.has(job.source.key)
        var result = Result(item: job.item, size: job.size, slice: job.slice, isThere: false), print: Print?
        defer { if job.isStudy { lock.withLock { studies.append(Studied(item: job.item, print: print)) } } }
        func finish() { lock.withLock { results.append(result) } }

        if job.size == .small, let old = saved[job.source.key], !isOutdated(old, job.source) {
            old.withUnsafeBytes { bytes in
                let note = bytes.loadUnaligned(fromByteOffset: Squeezed.size(64), as: Note.self)
                (result.average, result.ink, result.aspect) = (note.average, Int(note.ink), note.aspect)
                put(bytes.baseAddress!, job)
            }
            result.isThere = true
            finish()
            if !isStudy { return }
        }
        guard let image = Decode.image(job.source, short: isStudy ? Brain.side : side, photos: photos), image.width > 0, image.height > 0 else { return result.isThere ? () : finish() }
        if !result.isThere {
            let squeezed = Squeezed(Decode.pixels(image, width: side, height: side), side: side)
            squeezed.bytes.withUnsafeBytes { put($0.baseAddress!, job) }
            result.isThere = true
            if job.size == .small {
                let sum = squeezed.tiny.reduce(SIMD4<UInt32>.zero) { $0 &+ SIMD4<UInt32>(truncatingIfNeeded: $1) }
                result.average = Color.packed(SIMD4<UInt8>(truncatingIfNeeded: sum / UInt32(squeezed.tiny.count))) | 0xFF00_0000
                result.ink = Color.ink(of: squeezed.tiny)
                result.aspect = min(12, max(1 / 12, Float(image.width) / Float(image.height)))
                var record = squeezed.bytes.withUnsafeBytes { Data($0) }
                withUnsafeBytes(of: Note(average: result.average, ink: UInt32(result.ink), aspect: result.aspect)) { record.append(contentsOf: $0) }
                saved.add(job.source.key, record)
            }
            finish()
        }
        if isStudy, let note = study(job.source, image) { memory.add(job.source.key, note); print = note.print }
    }

    /// Videos that start in the dark used to have a black picture.
    private func isOutdated(_ record: Data, _ item: Item) -> Bool {
        guard item.isVideo else { return false }
        let note = record.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: Squeezed.size(64), as: Note.self) }
        return note.edition == 0 && (0..<3).allSatisfy { note.average >> ($0 * 8) & 255 < 24 }
    }

    /// Shows a picture to the brain. Of a video it sees four moments, so it doesn't matter where in there the dog is.
    private func study(_ item: Item, _ image: CGImage) -> Memory.Note? {
        guard item.isVideo else { return brain.look(at: image).map { Memory.Note(print: $0) } }
        let (frames, seconds) = Decode.moments(item, longest: Brain.side * 3 / 2, photos: photos), prints = (frames.isEmpty ? [image] : frames).compactMap(brain.look)
        return prints.isEmpty ? nil : Memory.Note(print: Print(of: prints), seconds: Float(seconds))
    }

    /// Copies the picture and its smaller copies to its place.
    private func put(_ bytes: UnsafeRawPointer, _ job: Job) {
        var side = job.size.rawValue, level = 0, at = bytes
        let sheet = lock.withLock { job.size == .small ? sheets[job.item >> 12] : job.size == .medium ? medium : large }
        while side >= 4 {
            let x = job.size == .small ? (job.item & 63) * side : 0, y = job.size == .small ? (job.item >> 6 & 63) * side : 0
            sheet.replace(region: MTLRegionMake2D(x, y, side, side), mipmapLevel: level, slice: job.size == .small ? 0 : job.slice, withBytes: at, bytesPerRow: side * 2, bytesPerImage: side * side / 2)
            at += side * side / 2
            side /= 2; level += 1
        }
    }
}

/// Decides which bigger pictures stay on the graphics card: the ones you looked at last.
final class Shelf {
    let size: Pictures.Size
    private var place: [Int: Int] = [:], owner: [Int], used: [Int], ready: [Double]
    private var wishes: [(item: Int, pixels: Float)] = []
    private var frame = 0, asked = 0

    init(_ size: Pictures.Size, count: Int) {
        self.size = size
        owner = Array(repeating: -1, count: count)
        used = Array(repeating: -1000, count: count)
        ready = Array(repeating: .infinity, count: count)
    }

    /// The picture of an item, and how far it has sharpened. Remembers what's missing.
    func find(_ item: Int, _ pixels: Float, now: Double) -> (picture: UInt32, sharpness: Float)? {
        guard let p = place[item] else { wishes.append((item, pixels)); return nil }
        used[p] = frame
        guard ready[p] <= now else { return nil }
        return (UInt32(size == .medium ? 1 : 2) << 16 | UInt32(p), Float(min(1, max(0.001, (now - ready[p]) / 0.22))))
    }

    /// Orders what was missing in this frame, the biggest first, and never more than the threads can handle at once.
    func order(from items: [Item], _ pictures: Pictures) {
        frame += 1
        defer { wishes.removeAll(keepingCapacity: true) }
        guard !wishes.isEmpty, asked < 24 else { return }
        var jobs: [Pictures.Job] = []
        let free = owner.indices.filter { used[$0] < frame - 20 && (owner[$0] < 0 || ready[$0] < .infinity) }.sorted { used[$0] < used[$1] }
        for (wish, p) in zip(wishes.sorted { $0.pixels > $1.pixels }.prefix(24 - asked), free) {
            if owner[p] >= 0 { place[owner[p]] = nil }
            owner[p] = wish.item; place[wish.item] = p; used[p] = frame; ready[p] = .infinity
            jobs.append(Pictures.Job(item: wish.item, source: items[wish.item], size: size, slice: p))
        }
        asked += jobs.count
        pictures.fetch(jobs)
    }

    func arrived(_ r: Pictures.Result, now: Double) { asked -= 1; ready[r.slice] = r.isThere ? now : .greatestFiniteMagnitude }
    func isSharpening(now: Double) -> Bool { ready.contains { (0..<0.3).contains(now - $0) } }
}
