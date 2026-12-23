import AppKit

/// Three things it does with your photos: it holds up one from this day, it turns one into pixels, and it eats what you
/// don't need.
extension Stage {
    /// What it's holding up, or could be.
    final class Memories {
        var name = "", list: [Int] = [], cover = 0
        var up = Spring(0, response: 0.5, damping: 0.62), since = 0.0, isUp = false
        var isThere: Bool { !list.isEmpty }
    }
    final class Studio { var item: Int?, size = -1, print: Booth.Print?, isBusy = false, saved: URL?, until = -9.0 }
    /// What it wants to eat, and what it ate.
    final class Dinner {
        var finds: [Int: Doubles.Find] = [:], order: [Int] = [], part: Double?, isOn = false, isAsking = false, task: Task<Void, Never>?
        var eaten: [(from: String, to: URL)] = [], before: [Int] = [], bytes = 0, inPhotos = 0
        var line: String? { part.map { "looking for doubles: \(Int($0 * 100))%" } }
    }

    // MARK: This day, back then

    /// Looks for something from this day in another year. The nicest of those is the one it holds up.
    func findMemory() async {
        guard !dinner.isOn else { return }
        let order = everything, items = library.items, memory = pictures.memory, photos = library.photos
        let found = await Task.detached(priority: .utility) { () -> (name: String, list: [Int], cover: Int)? in
            let c = Calendar.current, now = Date.now
            for reach in [0, 3] { for back in 1...20 {
                guard let day = c.date(byAdding: .year, value: -back, to: now) else { continue }
                let from = c.startOfDay(for: day).addingTimeInterval(-86400 * Double(reach)).timeIntervalSinceReferenceDate, to = from + 86400 * Double(1 + 2 * reach)
                let near = order.filter { n in let i = items[n]; return i.date >= from && i.date < to && !i.isScreenshot && !i.isVideo && min(i.width, i.height) >= 600 }
                guard !near.isEmpty else { continue }
                var nice: [(n: Int, how: Float)] = []
                for n in near.prefix(24) {
                    if let b = memory.beauty(items[n].key) { nice.append((n, b)); continue }
                    guard let image = Decode.image(items[n], short: Brain.side, photos: photos) else { continue }
                    let b = await Beauty.judge(image) ?? -1
                    memory.judge(items[n].key, b); nice.append((n, b))
                }
                // A photo of a receipt isn't a memory.
                guard let best = nice.max(by: { $0.how < $1.how }), best.how > -0.35 else { continue }
                let years = back == 1 ? "a year ago" : "\(Stage.words(back)) years ago"
                return (reach == 0 ? years + " today" : "this week, " + years, [best.n] + near.filter { $0 != best.n }, best.n)
            } }
            return nil
        }.value
        memories.list = found?.list ?? []; memories.name = found?.name ?? ""; memories.cover = found?.cover ?? 0
        if let found { hurry([found.cover]) }
    }
    nonisolated static func words(_ n: Int) -> String { n < 13 ? ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve"][n] : String(n) }

    /// Once a day it comes up with it by itself.
    func offerMemory() {
        guard memories.isThere, !memories.isUp, since > 2.4, newsLine == nil, updater.news == nil, !focus.isOn, grip == nil, menu.selected == nil, typed.isEmpty, seat == .label, frog.art.age.rawValue >= Growth.Age.little.rawValue || calm else { return }
        let today = Calendar.current.startOfDay(for: .now)
        guard (Kept.store.object(forKey: "memory.day") as? Date) != today else { return }
        Kept.store.set(today, forKey: "memory.day")
        holdUp()
    }

    private func holdUp() {
        memories.isUp = true; memories.since = now
        memories.up.goal = 1; if calm { memories.up.jump(to: 1) }
        frog.isLifting = true
        frog.play(.wake); sounds.news()
        say("A memory: \(memories.name)")
    }
    func putAway() { guard memories.isUp else { return }; memories.isUp = false; memories.up.goal = 0; if calm { memories.up.jump(to: 0) }; frog.isLifting = false }

    /// "Memories", or a click on the photo.
    func openMemory() {
        guard memories.isThere else { frog.play(.no); return mention("nothing from this day, in any year", for: 4) }
        let (list, name) = (memories.list, memories.name)
        putAway()
        showAll(list, called: name)
    }

    func stepMemory(_ dt: Double) -> Bool {
        if memories.isUp, scene != .menu || now - memories.since > 16 || grip != nil { putAway() }
        let old = memories.up.value
        memories.up.step(dt)
        return abs(old - memories.up.value) > 0.0005
    }

    /// Where the photo is, above its hands.
    var memoryFrame: CGRect {
        guard memories.up.value > 0.02, memories.isThere else { return .zero }
        let k = memories.up.value, shape = clamp(Double(library.items[memories.cover].aspect), 0.7, 1.5), h = 116.0 * k, w = h * shape
        let low = frog.screen(CGPoint(x: 0, y: -14), frog.pose()).y + 4
        return CGRect(x: frog.ground.x - w / 2 - 8 * k, y: low - h - 26 * k, width: w + 16 * k, height: h + 26 * k)
    }

    // MARK: The photo booth

    /// A click on the frog while a photo is open: the photo falls apart into pixels. Another click makes them bigger.
    func pixelate() {
        guard let i = preview.item, !preview.isMovie, !studio.isBusy else { return }
        if studio.item != i { studio.item = i; studio.size = -1 }
        studio.size += 1; studio.print = nil; studio.saved = nil
        studio.until = now + 1.1
        sounds.look(); frog.hop(height: 10)
        // After the biggest ones you get your photo back.
        guard studio.size < Booth.sizes.count else { studio.size = -1; studio.item = nil; preview.develop(nil); return }
        studio.isBusy = true
        let item = library.items[i], photos = library.photos, blocks = Booth.sizes[studio.size], renderer = renderer
        Task {
            let made = await Task.detached(priority: .userInitiated) { Decode.image(item, longest: 640, photos: photos, original: true).map { Booth.develop($0, blocks: blocks) } }.value
            studio.isBusy = false
            guard let made, preview.item == i, studio.item == i else { return }
            studio.print = made
            let (dots, w, h) = Booth.enlarge(made, to: 1536)
            preview.develop(renderer.texture(dots, width: w, height: h))
            Growth.did(.pixeled)
            say("Pixel art. Click the label to keep it")
        }
    }
    var isDeveloped: Bool { studio.print != nil && studio.item == preview.item && preview.item != nil }

    /// What the label says while a photo is open. Nil if it's just the photo.
    func studioLine(_ isOnFrog: Bool) -> Label.Text? {
        guard preview.item != nil, !preview.isMovie else { return nil }
        if isDeveloped {
            if studio.saved != nil { return .words("it's in your froggy folder", note: "show me") }
            return isOnFrog ? .words(studio.size == Booth.sizes.count - 1 ? "back to the photo" : "bigger pixels") : .words("keep it?", note: "click here")
        }
        return isOnFrog ? .words("make it pixels") : nil
    }

    func keepPrint() {
        if let done = studio.saved { return NSWorkspace.shared.activateFileViewerSelecting([done]) }
        guard let p = studio.print, let i = studio.item else { return }
        let file = Booth.place(name(i), in: froggy.room)
        guard Booth.write(p, to: file) else { frog.play(.no); return mention("i can't save it there", for: 3) }
        studio.saved = file
        sounds.keep(); frog.hop(height: 24)
        say("Saved in your Froggy folder")
    }
    /// The picture as a file, to copy it.
    func printFile() -> String? {
        guard isDeveloped, let p = studio.print, let i = studio.item else { return nil }
        if let saved = studio.saved { return saved.path }
        let file = Booth.place(name(i), in: FileManager.default.temporaryDirectory.appending(path: "phota-booth"))
        return Booth.write(p, to: file) ? file.path : nil
    }

    // MARK: Cleaning up

    func lookForDoubles() {
        guard hasPhotos, !everything.isEmpty else { return mention("let me find your photos first", for: 4) }
        guard dinner.part == nil else { return mention("i'm looking", for: 2) }
        if preview.item != nil { shut() }
        if scene == .talk { leaveTalk() } else if scene == .wall { leave() } else if scene == .songs { leaveSongsQuietly(); showMenu() }
        dinner.part = 0
        sounds.ask()
        let known = Dinner.sharp, items = everything.map { ($0, library.items[$0]) }, tidy = Doubles(home: froggy.home, items: items, photos: library.photos, known: known)
        dinner.task = Task {
            let dinner = dinner, finds = await tidy.look { part in Task { @MainActor in if dinner.part != nil { dinner.part = max(dinner.part ?? 0, part) } } }
            dinner.part = nil
            guard !Task.isCancelled else { return }
            guard !finds.isEmpty else { frog.play(.wake); sounds.found(); return mention("all clean! nothing to eat", for: 6) }
            serve(finds)
        }
    }

    private func serve(_ finds: [Doubles.Find]) {
        var all: [Int: Doubles.Find] = [:], order: [Int] = []
        for f in finds { let n = f.number ?? library.adopt(f.item); if all[n] == nil { order.append(n) }; all[n] = f }
        grow()
        pictures.fetch(order.filter { !wall.hasPicture($0) }.map { .init(item: $0, source: library.items[$0]) })
        dinner.finds = all; dinner.order = order
        // You may be somewhere else by now. Then it waits until you're back.
        guard scene == .menu || scene == .wall && typed.isEmpty && preview.item == nil else { dinner.isOn = false; return mention("i found \(order.count) to eat. say clean up", for: 8) }
        showAll(order, called: "shall i eat these?")
        dinner.isOn = true
        say("\(order.count) photos you may not need. Click one to keep it")
    }

    func dinnerLine(_ i: Int?) -> Label.Text {
        guard let i, let f = dinner.finds[i] else { return .words("shall i eat these?", note: "\(dinner.order.count)") }
        let why = switch f.reason { case .copy(let n): "same as " + Stage.trim(n); case .smaller(let n): "a small copy of " + Stage.trim(n); case .blurry: "a bit blurry" }
        return .words(why, note: "click to keep it")
    }
    static func trim(_ s: String) -> String { s.count > 26 ? s.prefix(12) + "..." + s.suffix(11) : s }

    /// This one stays.
    func spare(_ i: Int) {
        dinner.order.removeAll { $0 == i }; dinner.finds[i] = nil
        sounds.put()
        guard !dinner.order.isEmpty else { dinner.isOn = false; wall.arrange([], in: area, scale: scale, wanted: nil); mention("okay, they all stay", for: 4); return showMenu() }
        rebase("shall i eat these?", dinner.order)
        wall.arrange(dinner.order, in: area, scale: scale, wanted: nil)
    }

    func askToEat() {
        guard dinner.isOn, !dinner.order.isEmpty else { return }
        let all = dinner.order.compactMap { dinner.finds[$0] }, blurry = all.filter { $0.reason == .blurry }.count, doubles = all.count - blurry, bytes = all.reduce(0) { $0 + $1.size }, inPhotos = all.filter { $0.item.path == nil }.count
        let what = [doubles > 0 ? "\(doubles) \(doubles == 1 ? "double" : "doubles")" : "", blurry > 0 ? "\(blurry) blurry \(blurry == 1 ? "one" : "ones")" : ""].filter { !$0.isEmpty }.joined(separator: " and ")
        backToPerch()
        dinner.isAsking = true
        go(.talk)
        paper.resize(size, anchor: paperSpot)
        sounds.may()
        paper.open(.talk, from: paperSpot)
        paper.begin("clean up my photos"); paper.busy = nil
        paper.foot = .init(title: "shall i eat \(all.count == 1 ? "this photo" : "these \(all.count) photos")?", words: what + (bytes > 0 ? ", \(Files.size(bytes))" : ""), detail: "of every double, the best one stays. they go to the trash, so you can still get them back." + (inPhotos > 0 ? " for the \(inPhotos) in the photos app, macos asks you once more." : ""), buttons: [.init(id: "eat-them", title: "yes, eat them", isMain: true), .init(id: "eat-not", title: "not yet")])
        say("Shall I eat these \(all.count) photos?")
    }

    /// Back to the photos, as they were.
    func stopAsking() { dinner.isAsking = false; paper.close(); sounds.paper(false); go(.wall) }

    func eat() {
        let all = dinner.order.compactMap { n in dinner.finds[n].map { (n, $0) } }
        dinner.isAsking = false; dinner.isOn = false
        paper.close(); sounds.answer(true)
        go(.wall)
        if !calm { frog.play(.inhale); sounds.inhale(0.62); frog.fat.response = 0.5; frog.fat.damping = 0.8; frog.fat.goal = 0.9; wall.swallow(at: frog.mouth()) }
        Task {
            try? await Task.sleep(for: .milliseconds(calm ? 50 : 760))
            frog.stop(.inhale); if !calm { frog.play(.gulp); sounds.gulp() }
            let home = froggy.home
            var gone: Set<Int> = []
            dinner.eaten = []; dinner.before = everything; dinner.bytes = 0; dinner.inPhotos = 0
            for (n, f) in all { if let p = f.item.path, let to = Files.trash(p, home: home) { dinner.eaten.append((p, to)); dinner.bytes += f.size; gone.insert(n) } }
            let assets = all.compactMap { n, f -> (Int, Int)? in if case .asset(let a) = f.item.place { (n, a) } else { nil } }
            if !assets.isEmpty, await library.photos.remove(assets.map(\.1)) { gone.formUnion(assets.map(\.0)); dinner.inPhotos = assets.count }
            forget(gone)
            frog.fat.response = 0.9; frog.fat.damping = 1; frog.fat.goal = 0
            wall.arrange([], in: area, scale: scale, wanted: nil)
            Growth.did(.tidied)
            told(gone.count, of: all.count)
        }
    }

    private func told(_ gone: Int, of all: Int) {
        enterTalk()
        paper.open(.talk, from: paperSpot)
        paper.begin("clean up my photos"); paper.busy = nil
        guard gone > 0 else { frog.play(.no); paper.say("that didn't work. they're all still there."); return }
        paper.say("mm! \(gone) \(gone == 1 ? "photo" : "photos")" + (dinner.bytes > 0 ? ", \(Files.size(dinner.bytes))" : "") + "." + (dinner.eaten.isEmpty ? "" : " they're in the trash.") + (gone < all ? " \(all - gone) didn't want to go." : "") + (dinner.inPhotos > 0 ? " the ones from the photos app are in its recently deleted album." : ""))
        paper.foot = .init(buttons: (dinner.eaten.isEmpty ? [] : [.init(id: "spit-out", title: "put them back")]) + [.init(id: "leave", title: "thank you", isMain: true)])
    }

    /// It wasn't chewing yet.
    func spitOut() {
        var back = 0
        for (from, to) in dinner.eaten where !FileManager.default.fileExists(atPath: from) { if (try? FileManager.default.moveItem(at: to, to: URL(filePath: from))) != nil { back += 1 } }
        recall(dinner.before)
        dinner.eaten = []
        frog.play(.spit); sounds.cards(3)
        paper.foot = nil
        paper.part(); paper.say("there. \(back == 1 ? "it's" : "all \(back) are") back where \(back == 1 ? "it was" : "they were").")
    }

    func press(album id: String) -> Bool {
        switch id {
        case "eat-them": eat()
        case "eat-not": stopAsking()
        case "spit-out": spitOut()
        default: return false
        }
        return true
    }
}

extension Stage.Dinner { static let sharp = RecordFile(name: "sharp-1", size: 4) }
