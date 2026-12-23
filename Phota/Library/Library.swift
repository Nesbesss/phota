import Foundation

/// Every photo and video on this Mac. Each one has a number that never changes, so everyone else can talk about "item 12".
final class Library {
    private(set) var items: [Item] = []
    /// How many different ones this scan has found so far.
    private(set) var found = 0
    private(set) var isDone = false
    let photos = PhotosLibrary()

    private let heads = RecordFile(name: "heads-1", size: Scan.headSize)
    private var numbers: [Key: Int] = [:]
    /// The scan in which each item was last seen.
    private var seen: [Int] = []
    private var round = 0
    private var scan: Scan?
    private var fromPhotos: [Item]?
    /// The Photos app is asked only once, because everyone points at its answer.
    private var asked: Task<[Item], Never>?
    /// Found, but not taken in yet.
    private var arriving: ArraySlice<Item> = []

    /// Home, and the files in iCloud Drive that are on this Mac.
    static var everywhere: [String] {
        [NSHomeDirectory(), NSHomeDirectory() + "/Library/Mobile Documents/com~apple~CloudDocs"].filter { FileManager.default.fileExists(atPath: $0) }
    }

    /// `quietly` takes longer, but nobody notices.
    func start(_ folders: [String], withPhotos: Bool, quietly: Bool = false) {
        scan?.cancel()
        round += 1; found = 0; isDone = false; arriving = []
        fromPhotos = withPhotos ? nil : []
        let scan = Scan(heads: heads, quietly: quietly)
        self.scan = scan
        scan.start(folders)
        if withPhotos { Task { let items = await inPhotos(); if self.scan === scan { fromPhotos = items } } }
    }

    private func inPhotos() async -> [Item] {
        if asked == nil { asked = Task { [photos] in await photos.load() } }
        return await asked!.value
    }

    /// Takes back what was there last time, so there's something to show before the scan is over.
    func restore(_ old: [Item], withPhotos: Bool) async {
        round += 1
        for item in old + (withPhotos ? await inPhotos() : []) { add(item) }
    }

    /// The number of an item, by what's in it.
    func number(_ key: Key) -> Int? { numbers[key] }

    func stop() { scan?.cancel(); scan = nil }

    /// Takes in what turned up since the last call, a bit at a time so the animation never has to wait.
    func update() {
        guard let scan, !isDone else { return }
        let (new, isOver) = scan.take()
        arriving += new
        if let more = fromPhotos, !more.isEmpty { arriving += more; fromPhotos = [] }
        let start = ContinuousClock.now
        var n = 0
        while n < arriving.count, n % 32 != 0 || start.duration(to: .now) < .milliseconds(2) { add(arriving[arriving.startIndex + n]); n += 1 }
        arriving = arriving.dropFirst(n)
        guard isOver, fromPhotos != nil, arriving.isEmpty else { return }
        isDone = true
        heads.flush()
        self.scan = nil
    }

    /// One that isn't in any list, but that can be looked at.
    func adopt(_ item: Item) -> Int {
        if let i = numbers[item.key] { return i }
        numbers[item.key] = items.count
        items.append(item); seen.append(-1)
        return items.count - 1
    }

    private func add(_ item: Item) {
        guard let i = numbers[item.key] else {
            numbers[item.key] = items.count
            items.append(item)
            seen.append(round)
            found += 1
            return
        }
        guard seen[i] == round else { seen[i] = round; items[i] = item; found += 1; return }
        // A copy. The one closest to home stands for all of them.
        items[i].copies += 1
        items[i].date = min(items[i].date, item.date)
        if item.path != nil, item.depth < items[i].depth { items[i].place = item.place; items[i].depth = item.depth }
    }

    /// Everything from the last scan, newest first. Sorting takes a while, so it happens elsewhere.
    func newestFirst() async -> [Int] {
        let items = items, seen = seen, round = round
        return await Task.detached(priority: .userInitiated) { items.indices.filter { seen[$0] == round }.sorted { (items[$0].date, $1) > (items[$1].date, $0) } }.value
    }
}
