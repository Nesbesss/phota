import Foundation

/// Everything the frog does by itself. It keeps the time, looks at what's cheap to look at, and lets a worker think about the
/// rest, one job after the other. What comes out waits until you're there. It's a plain file on this Mac, next to the cards.
final class Jobs {
    private struct File: Codable { var next = 1, jobs: [Job] = [], news: [News] = [] }

    private(set) var all: [Job] = [], news: [News] = []
    private var next = 1
    let presence = Presence()
    private unowned let froggy: Froggy
    private let url: URL
    private lazy var worker = Worker(froggy)

    /// What it's thinking about right now, and what it does for that.
    private(set) var working: Int?, doing: (what: Froggy.Doing, words: String) = (.thinking, "")
    private var busy: Set<Int> = [], line: [Int] = [], hurried: Set<Int> = []
    private var timer: Timer?, awake: (any NSObjectProtocol)?, isOn = false
    private var eyes: [String: any DispatchSourceFileSystemObject] = [:]

    var isBusy: Bool { !busy.isEmpty }

    /// Something was planned, stopped, or is being done.
    var onChange: () -> Void = {}
    /// You're there, and there's news. True if it got to you.
    var onNews: () -> Bool = { false }
    /// How many things it still has to tell you.
    var onUnread: (Int) -> Void = { _ in }

    #if DEBUG
    /// A test can't wait until the morning.
    static var ahead = 0.0 { didSet { onLeap() } }
    static var onLeap: () -> Void = {}
    static var now: Date { .now.addingTimeInterval(ahead) }
    #else
    static var now: Date { .now }
    #endif

    init(folder: URL, _ froggy: Froggy) {
        self.froggy = froggy
        url = folder.appending(path: "jobs.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        if let d = try? Data(contentsOf: url), let f = try? decoder.decode(File.self, from: d) { all = f.jobs; news = f.news; next = f.next }
        // You took its card off the home screen. Then it doesn't have to make it anymore.
        all.removeAll { j in j.card.map { froggy.shelf.card($0)?.isKept != true } ?? false || j.trick.map { froggy.tricks.trick($0) == nil } ?? false }
        froggy.shelf.awaited = Set(unread.compactMap(\.card))
        froggy.shelf.wrapped = Set(unread.compactMap(\.card).filter { froggy.shelf.card($0)?.isKept == true })
        presence.onBack = { [weak self] in
            self?.tellYou()
            // After a nap, the internet needs a moment to come back too.
            Task { try? await Task.sleep(for: .seconds(6)); self?.look() }
        }
        #if DEBUG
        Jobs.onLeap = { [weak self] in self?.look() }
        #endif
        NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.wind() } }
        NotificationCenter.default.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(File(next: next, jobs: all, news: news)) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? data.write(to: url, options: .atomic)
        // Only for you.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    // MARK: Planning

    func job(_ id: Int) -> Job? { all.first { $0.id == id } }
    /// The one that makes this card.
    func job(for c: Card) -> Job? { all.first { $0.card == c.number } }
    var nextID: Int { next }

    /// Without its card, a job has nothing to do. Bring the card back, and it goes on.
    private func isResting(_ j: Job) -> Bool { j.card.map { froggy.shelf.card($0)?.isKept != true } ?? false }
    /// What it does for you now, the first one first.
    var active: [Job] { all.filter { !isResting($0) }.sorted { ($0.next ?? .distantFuture) < ($1.next ?? .distantFuture) } }

    func add(_ job: Job, replacing old: Int? = nil) {
        if let old, let n = all.firstIndex(where: { $0.id == old }) { all[n] = job } else { all.append(job) }
        next = max(next, job.id) + 1
        save(); onChange(); look()
    }

    /// You did the trick already, or you said not now.
    func done(with trick: Int) { read(news.filter { $0.trick == trick }.map(\.id)) }

    @discardableResult
    func remove(_ id: Int) -> Bool {
        guard let n = all.firstIndex(where: { $0.id == id }) else { return false }
        all.remove(at: n); line.removeAll { $0 == id }
        if working == id { worker.stop() }
        save(); onChange(); arm()
        return true
    }

    /// Everything, together with the notebook.
    func clear() { all = []; news = []; line = []; froggy.shelf.wrapped = []; froggy.shelf.awaited = []; worker.stop(); save(); onChange(); onUnread(0); arm() }

    private func change(_ id: Int, _ what: (inout Job) -> Void) { if let n = all.firstIndex(where: { $0.id == id }) { what(&all[n]) } }

    // MARK: Keeping time

    func start() { isOn = true; onUnread(unread.count); look() }
    func stop() { isOn = false; timer?.invalidate(); timer = nil; watch(); worker.stop() }

    /// Your Mac went to another place, or to summer time.
    private func wind() { for n in all.indices where all[n].minute != nil && all[n].date == nil { if let at = all[n].next, at > Jobs.now { all[n].next = all[n].following(Jobs.now) } }; save(); arm() }

    /// An eye on every folder something should land in, so you hear it right away and not a minute later.
    private func watch() {
        let wanted = isOn ? Set(active.compactMap(\.watch?.folder).filter { !$0.isEmpty }) : []
        for (folder, eye) in eyes where !wanted.contains(folder) { eye.cancel(); eyes[folder] = nil }
        for folder in wanted where eyes[folder] == nil {
            let f = open(folder, O_EVTONLY)
            guard f >= 0 else { continue }
            let eye = DispatchSource.makeFileSystemObjectSource(fileDescriptor: f, eventMask: [.write, .delete, .rename], queue: .main)
            eye.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.stirred(folder) } }
            eye.setCancelHandler { close(f) }
            eyes[folder] = eye
            eye.resume()
        }
    }

    /// Something moved in there. It looks when it has settled.
    private func stirred(_ folder: String) {
        if let eye = eyes[folder], !eye.data.isDisjoint(with: [.delete, .rename]) { eye.cancel(); eyes[folder] = nil }
        let soon = Jobs.now.addingTimeInterval(2.5)
        for n in all.indices where all[n].watch?.folder == folder && (all[n].next ?? .distantFuture) > soon && all[n].tries == 0 { all[n].next = soon }
        arm()
    }

    /// The alarm for whatever comes first.
    private func arm() {
        timer?.invalidate(); timer = nil
        watch()
        // Without this, macOS lets an app that's in the background doze off. The Mac itself may still sleep.
        if isOn, !all.isEmpty { if awake == nil { awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "the frog has something planned") } } else if let a = awake { ProcessInfo.processInfo.endActivity(a); awake = nil }
        guard isOn else { return }
        let first = active.filter { !busy.contains($0.id) }.compactMap(\.next).min()?.timeIntervalSince(Jobs.now)
        // There's news, and you're not there or you're busy. It looks again in a moment.
        let wait = min(first ?? .infinity, news.contains { !$0.isTold && !$0.isRead } ? 1.5 : .infinity)
        guard wait < .infinity else { return }
        let t = Timer(timeInterval: max(0.2, min(wait, 900)), repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        t.tolerance = wait > 60 ? 2 : 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Is it time for something?
    func look() {
        guard isOn, froggy.notebook.hasYes else { return arm() }
        let now = Jobs.now
        for j in active where !busy.contains(j.id) {
            guard let at = j.next, at <= now else { continue }
            if now.timeIntervalSince(at) > j.patience { change(j.id) { $0.next = j.following(now) }; save(); continue }
            run(j.id)
        }
        tellYou()
        arm()
    }

    /// Now, because you want to see what comes out.
    func hurry(_ id: Int) { guard !busy.contains(id) else { return }; hurried.insert(id); run(id); arm() }

    // MARK: Doing it

    private func run(_ id: Int) {
        busy.insert(id)
        Task {
            await perform(id)
            busy.remove(id); hurried.remove(id)
            save(); onChange(); arm()
        }
    }

    private func perform(_ id: Int) async {
        guard let job = job(id) else { return }
        var seen = "", file: String?, words = job.say
        if let w = job.watch, !hurried.contains(id) {
            switch await glance(w, job) {
            case .no: return change(id) { $0.next = $0.following(Jobs.now); $0.tries = 0; $0.trouble = "" }
            case .blind(let why): return change(id) { $0.next = $0.following(Jobs.now); $0.tries += 1; $0.trouble = $0.tries > 3 ? why : "" }
            case .yes(let what, let f, let said): seen = what; file = f; words = said
            }
        }
        if job.task.isEmpty {
            // A reminder that had to wait says when it was for.
            let isLate = job.watch == nil && job.next.map { Jobs.now.timeIntervalSince($0) > 900 } ?? false
            post(job, (words.isEmpty ? seen : words) + (isLate ? " (that was for \(Job.moment(job.next!, now: Jobs.now)))" : ""), file: file)
            return over(id, happened: true)
        }
        // One at a time, and not with the last bit of your limits.
        line.append(id)
        while working != nil || line.first != id { try? await Task.sleep(for: .milliseconds(300)); guard self.job(id) != nil else { line.removeAll { $0 == id }; return } }
        line.removeFirst()
        if froggy.used > 0.92, !hurried.contains(id) { return change(id) { $0.next = Jobs.now.addingTimeInterval(1800); $0.trouble = "saving your claude limits" } }
        working = id; doing = (.thinking, "")
        onChange()
        // Your Mac doesn't fall asleep in the middle of it.
        let up = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "the frog is making something")
        worker.onDoing = { [weak self] d, w in self?.doing = (d, w.isEmpty ? self?.doing.words ?? "" : w) }
        let out = await worker.work(job, seen: seen, now: Jobs.now)
        ProcessInfo.processInfo.endActivity(up)
        working = nil
        guard self.job(id) != nil else { return }
        if let t = out.trouble, out.card == nil, out.words.isEmpty { return failed(job, t) }
        change(id) { $0.memo = out.memo }
        deliver(job, out, file)
        over(id, happened: job.every == nil || job.watch != nil || out.card != nil || !out.words.isEmpty)
    }

    /// It's done for now. Or for good.
    private func over(_ id: Int, happened: Bool) {
        change(id) { $0.tries = 0; $0.trouble = "" }
        guard let job = job(id) else { return }
        // What you tried out keeps its time.
        if hurried.contains(id), let at = job.next, at > Jobs.now { return }
        let next = happened && !job.isRegular ? nil : job.following(Jobs.now)
        if next == nil { all.removeAll { $0.id == id } } else { change(id) { $0.next = next } }
    }

    private func failed(_ job: Job, _ t: Froggy.Trouble) {
        let why = switch t { case .notInstalled: "i can't find claude code"; case .signedOut: "claude code isn't signed in"; case .offline: "i couldn't reach claude"; case .noModel: "that model isn't in your claude plan"; case .usedUp: "your claude limit was used up"; case .other(let w): w.isEmpty ? "i lost my train of thought" : w }
        let waits = [60.0, 300, 900, 3600], n = job.tries
        // What it was waiting for still counts.
        change(job.id) { $0.isTrue = job.isTrue; $0.seen = job.seen; $0.since = job.since }
        if case .usedUp(let until?) = t, until.timeIntervalSinceNow < 8 * 3600 { return change(job.id) { $0.next = Jobs.now.addingTimeInterval(max(60, until.timeIntervalSinceNow + 60)); $0.trouble = why } }
        if n < waits.count, !hurried.contains(job.id) { return change(job.id) { $0.tries += 1; $0.next = Jobs.now.addingTimeInterval(waits[n]); $0.trouble = why } }
        // It tried long enough. You should know, but only once.
        post(job, "\(job.name) didn't work: \(why)", file: nil)
        over(job.id, happened: true)
        change(job.id) { $0.trouble = why }
    }

    // MARK: Looking without thinking

    private enum Glance { case no, yes(String, file: String?, words: String), blind(String) }

    private func glance(_ w: Job.Watch, _ job: Job) async -> Glance {
        if !w.folder.isEmpty {
            guard let f = Jobs.newest(in: w.folder, called: w.name, since: job.since) else { return .no }
            // Still coming in? Then a moment later.
            if f.changed.timeIntervalSinceNow > -2 { return .no }
            change(job.id) { $0.since = f.added }
            let name = (f.path as NSString).lastPathComponent
            return .yes("there's a new file: \(f.path)", file: f.path, words: job.say.replacingOccurrences(of: "{file}", with: name))
        }
        guard let data = try? await CardSource.load(w.url) else { return .blind("the site can't be reached") }
        var f = Fill(data)
        let value = f.text(w.value)
        guard f.missing.isEmpty else { return .blind("the number isn't there anymore") }
        let isSo = Jobs.test(w, value, last: job.seen), wasSo = job.isTrue
        change(job.id) { $0.seen = value; $0.isTrue = isSo }
        // Once it's so, you hear it once, and not every ten minutes.
        guard isSo, w.test == .changes || !wasSo else { return .no }
        return .yes("\(w.value) is \(value) now", file: nil, words: f.text(job.say))
    }

    static func test(_ w: Job.Watch, _ value: String, last: String) -> Bool {
        switch w.test {
        case .above: (Double(value) ?? -.infinity) > (Double(w.than) ?? .infinity)
        case .below: (Double(value) ?? .infinity) < (Double(w.than) ?? -.infinity)
        case .equals: value.caseInsensitiveCompare(w.than) == .orderedSame || Double(value).map { $0 == Double(w.than) } ?? false
        case .not: value.caseInsensitiveCompare(w.than) != .orderedSame
        case .contains: value.localizedCaseInsensitiveContains(w.than)
        case .changes: !last.isEmpty && value != last
        }
    }

    /// The first thing that landed in a folder after this moment. Downloads that aren't finished don't count.
    static func newest(in folder: String, called words: String, since: Date) -> (path: String, added: Date, changed: Date)? {
        let keys: Set<URLResourceKey> = [.addedToDirectoryDateKey, .creationDateKey, .contentModificationDateKey], wanted = words.lowercased().split(separator: " ")
        let all = (try? FileManager.default.contentsOfDirectory(at: URL(filePath: folder), includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
        return all.compactMap { u -> (path: String, added: Date, changed: Date)? in
            let name = u.lastPathComponent.lowercased()
            guard !["crdownload", "download", "part", "partial", "tmp", "opdownload"].contains(u.pathExtension.lowercased()), wanted.allSatisfy({ name.contains($0) }), let v = try? u.resourceValues(forKeys: keys),
                  let added = v.addedToDirectoryDate ?? v.creationDate, added > since.addingTimeInterval(0.01) else { return nil }
            return (u.path, added, v.contentModificationDate ?? added)
        }.min { $0.added < $1.added }
    }

    /// Whether it can see what it has to watch, and what that says now.
    func check(_ job: inout Job) async -> (words: String, isFine: Bool) {
        guard let w = job.watch else { return ("", true) }
        if !w.folder.isEmpty {
            let p = froggy.manners.full(w.folder)
            guard Files.about(p)?.isFolder == true, !froggy.manners.isSecret(p), (try? FileManager.default.contentsOfDirectory(atPath: p)) != nil else { return ("You can't look in \(w.folder).", false) }
            job.watch!.folder = p
            return ("", true)
        }
        let data: JSON
        do { data = try await CardSource.load(w.url) } catch { return ("No numbers from there. " + CardSource.words(error), false) }
        var f = Fill(data)
        let value = f.text(w.value)
        guard f.missing.isEmpty else { return ("There's nothing at \(f.missing.joined(separator: ", ")). This is what's there: \(Fill.map(data).prefix(3000))", false) }
        if [.above, .below].contains(w.test), Double(value) == nil { return ("\"\(value)\" isn't a number, so it can't be above or below something.", false) }
        _ = f.text(job.say)
        guard f.missing.isEmpty else { return ("In say, there's nothing at \(f.missing.joined(separator: ", ")).", false) }
        job.seen = value
        job.isTrue = Jobs.test(w, value, last: value)
        if job.isTrue, !job.goesOn { return ("It's so already: \(w.value) is \(value) now. Tell them that, or ask what they'd like to wait for.", false) }
        return ("It says \(value) now.", true)
    }

    // MARK: Telling you

    var unread: [News] { news.filter { !$0.isRead } }

    private func deliver(_ job: Job, _ out: Worker.Outcome, _ file: String?) {
        let shelf = froggy.shelf
        var number: Int?
        if let d = out.card {
            if job.isRegular {
                if let c = job.card.flatMap(shelf.card), c.isKept { shelf.wrapped.insert(c.number); c.become(d.spec, data: d.data, fetched: d.data == nil ? nil : .now); shelf.changed(c); number = c.number } else {
                    let c = shelf.make(d.spec, data: d.data)
                    number = c.number
                    shelf.wrapped.insert(c.number)
                    // No room on your home screen? Then you get to see it, and that's it.
                    if shelf.keep(c) { change(job.id) { $0.card = c.number } } else { shelf.wrapped.remove(c.number); shelf.awaited.insert(c.number) }
                }
            } else { number = shelf.make(d.spec, data: d.data).number; shelf.awaited.insert(number!) }
        }
        // A card that gets new every two hours doesn't have to say so every time.
        if out.words.isEmpty, number == nil || job.every != nil && job.goesOn { return }
        post(job, out.words.isEmpty ? "\(job.name) is ready" : out.words, file: out.file ?? file, card: number)
    }

    private func post(_ job: Job, _ words: String, file: String?, card: Int? = nil) {
        // The new one is better than the one you haven't seen.
        if job.isRegular { news.removeAll { !$0.isRead && $0.name == job.name } }
        news.append(News(id: (news.last?.id ?? 0) + 1, name: job.name, words: words, card: card, file: file, at: Jobs.now, trick: job.trick))
        while news.count > 24 { news.removeFirst() }
        save(); onUnread(unread.count); tellYou()
    }

    /// It waits until you're there, and until you're not in the middle of something.
    private func tellYou() {
        guard news.contains(where: { !$0.isTold && !$0.isRead }), presence.isHere, onNews() else { return }
        for n in news.indices { news[n].isTold = true }
        save()
    }

    func read(_ ids: [Int]) {
        guard news.contains(where: { ids.contains($0.id) && !$0.isRead }) else { return }
        for n in news.indices where ids.contains(news[n].id) { news[n].isRead = true; news[n].isTold = true }
        froggy.shelf.awaited = Set(unread.compactMap(\.card))
        save(); onUnread(unread.count)
    }

    /// For the frog, when you ask what it does for you.
    var told: String {
        let now = Jobs.now
        let plans = active.isEmpty ? "Nothing is planned." : active.map { j in
            "plan \(j.id), \(j.name): \(j.when(now: now))\(j.next.map { ", next \(Job.moment($0, now: now))" } ?? "")\(j.card.map { ", makes card \($0)" } ?? "")\(j.trouble.isEmpty ? "" : ", went wrong: \(j.trouble)")\(j.id == working ? ", busy with it now" : "")\n  \(j.task.isEmpty ? "says: \(j.say)" : j.task)" + (j.watch.map { "\n  watches: " + ($0.folder.isEmpty ? "\($0.value) \($0.test.rawValue) \($0.than), last seen \(j.seen)" : "\($0.folder) \($0.name)") } ?? "")
        }.joined(separator: "\n")
        return plans + (news.isEmpty ? "" : "\n\nWhat you told them last: " + news.suffix(8).map { "\(Job.moment($0.at, now: now)), \($0.name): \($0.words)" }.joined(separator: "\n"))
    }
}
