import AppKit

/// What the frog does when you're not there, and how you hear about it.
extension Host {
    var jobs: Jobs { froggy.jobs }

    // MARK: Planning

    func doLater(_ input: JSON) async -> Wire.Answer {
        let old = input["replaces"].number.map { Int($0) }
        if let old, jobs.job(old) == nil { return .no("There's no plan \(old). See_plans shows you which ones there are.") }
        guard old != nil || jobs.active.count < Job.most else { return .no("There are \(Job.most) plans already, and that's the most. Ask which one may go.") }
        var job: Job
        do { job = try Job(input, id: old ?? jobs.nextID, now: Jobs.now) } catch { return .no("That plan isn't right yet:\n" + error.words) }
        if let n = job.card {
            guard let c = shelf.card(n) else { return .no("There's no card \(n). See_cards shows you which ones there are.") }
            guard shelf.keep(c) else { return .no("The home screen is full, with \(CardShelf.most) cards. Ask which one may go.") }
        } else if let old, job.isRegular { job.card = jobs.job(old)?.card }

        if let n = job.trick {
            guard let t = tricks.trick(n) else { return .no("There's no trick \(n). See_tricks shows you which ones there are.") }
            if job.say.isEmpty { job.say = "shall i do \(t.name)?" }
        }

        // Later nobody's there to say yes, so it asks now.
        let when = job.when(now: Jobs.now)
        if let w = job.watch, !w.url.isEmpty, !CardSource.isKnown(w.url) {
            let host = URL(string: w.url)?.host() ?? ""
            guard await froggy.ask4("may i look here by myself?", host, "\(when). this is all it sends:\n\(w.url)", key: "card " + host) else { return .no("The user said no to that page. Watch another one, or do it with a task.") }
        }
        job.links = Manners.links(in: job.task)
        let new = job.links.filter { !froggy.knows($0) && !CardSource.isKnown($0) }
        if !new.isEmpty {
            guard await froggy.ask4("may i open \(new.count == 1 ? "this page" : "these pages") by myself?", when, new.prefix(6).joined(separator: "\n")) else { return .no("The user said no to that. Plan it without those pages.") }
        }
        let check = await jobs.check(&job)
        guard check.isFine else { return .no(check.words) }
        jobs.add(job, replacing: old)
        if job.isNow { return .said("You're doing it right now, in the background, as plan \(job.id). They can go on with something else: you'll come and tell them when it's done. Say that in one short line.") }
        talk.job = job.id
        let often = job.watch == nil && !job.task.isEmpty ? job.every.map { 1440 / $0 } ?? 0 : 0
        return .said("Planned, as number \(job.id): \(when). \(job.next.map { "The first time is \(Job.moment($0, now: Jobs.now))." } ?? "") \(check.words)" + (often > 6 ? " You think about it \(Int(often)) times a day, and that uses their claude limits. Mention that." : "") + " They see the plan below your words, with a button to \(job.task.isEmpty ? "" : "try it now or ")drop it. One short line from you is enough.")
    }

    /// The plan it just made, below its words.
    func offerPlan(_ j: Job) {
        let isAlone = !Login.isOn
        var buttons: [Paper.Button] = []
        if !j.task.isEmpty, j.watch == nil { buttons.append(.init(id: "try-plan", title: "try it now", isMain: true)) }
        if isAlone { buttons.append(.init(id: "start-along", title: "start with my mac", isMain: buttons.isEmpty)) }
        buttons.append(.init(id: "drop-plan", title: "never mind"))
        paper.foot = .init(title: "\(j.name), \(j.when(now: Jobs.now))", detail: isAlone ? "i can only do this while phota is open. shall i start together with your mac?" : "", buttons: buttons)
    }

    /// True if it was one of these buttons.
    func press(plan id: String) -> Bool {
        guard ["try-plan", "drop-plan", "start-along"].contains(id) else { return false }
        guard let n = talk.job, jobs.job(n) != nil else { paper.foot = nil; return true }
        switch id {
        case "try-plan": sounds.button(); talk.job = nil; goodbye("on it!"); jobs.hurry(n)
        case "drop-plan": talk.job = nil; paper.foot = nil; jobs.remove(n); sounds.reset(); mention("okay, never mind", for: 2.5)
        default: Login.isOn = true; sounds.answer(true); paper.foot = nil; if Login.isOn, let j = jobs.job(n) { offerPlan(j) }
        }
        return true
    }

    // MARK: News

    /// What the frog has for you, on its label. Nil if you've seen everything.
    var newsLine: String? {
        let all = jobs.unread
        return all.count > 1 ? "\(all.count) things for you. click me" : all.first?.line
    }

    /// All of it on its paper, with the cards and the files. Then you can ask on.
    func showNews() {
        let all = Array(jobs.unread.suffix(6))
        guard !all.isEmpty else { return }
        enterTalk()
        sounds.paper(true)
        paper.open(.talk, from: paperSpot)
        paper.begin(all.count == 1 ? all[0].name : "while you were away")
        paper.busy = nil
        let words = all.count == 1 ? all[0].words : all.map { "- **\($0.name)**: \($0.words)" }.joined(separator: "\n"), cards = all.compactMap { $0.card.flatMap(shelf.card) }
        paper.say(words)
        talk.reply = words; talk.question = all[0].name; talk.about = nil; talk.moveOn(); talk.isHome = false
        let offers = Set(all.compactMap(\.trick)).filter { tricks.trick($0) != nil }
        if offers.count == 1 { talk.offered = offers.first }
        talk.card = cards.count == 1 ? cards[0] : nil
        talk.news = all.map { "\($0.name): \($0.words)" + ($0.card.map { " (card \($0))" } ?? "") + ($0.file.map { " (\($0))" } ?? "") }.joined(separator: "; ")
        if !cards.isEmpty { frog.play(.spit); sounds.cards(cards.count) }
        for c in cards { paper.put(c, from: frog.mouth()) }
        let files = all.compactMap(\.file).filter { FileManager.default.fileExists(atPath: $0) }
        if !files.isEmpty { showFiles(files) }
        jobs.read(all.map(\.id))
        // The label doesn't have to say it anymore.
        mention("", for: 0)
        say(words)
        offer()
    }

    // MARK: In the notebook

    /// What it does for you, on the first page.
    var planBlocks: [Paper.Block] {
        let all = jobs.active, now = Jobs.now
        guard !all.isEmpty else { return [] }
        return [.gap(4), .heading("what i do for you")] + all.map { j in
            .note(-j.id, "\(j.name): \(j.when(now: now))" + (j.id == jobs.working ? ". busy with it now" : j.trouble.isEmpty ? "" : ". \(j.trouble)"))
        } + [.gap(4)]
    }
}
