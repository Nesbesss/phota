import AppKit

/// What was asked, what the answer is so far, and what the frog is doing for it.
final class Talk {
    var reply = "", question = "", told = "", doing: Froggy.Doing?, work: Froggy.Doing?, worked = -9.0
    /// A question that waits for your yes, and files you gave it.
    var waiting: String?, fed: [String] = []
    /// The card it made last in this talk, and the one your next words are about. And whether you've gone home with it already.
    var card: Card?, about: Card?, isHome = false
    /// The plan it just made, and what it told you by itself right before this.
    var job: Int?, news = ""
    /// The trick it's doing right now, the one it just learned, and one it could do for you. And until when it keeps its top hat on.
    var trick: Trick?, learned: Int?, offered: Int?, bow = -9.0
    /// What you're going to show it, and the trick you just crossed out.
    var shows: String?, forgot: Trick?
    /// What a button on a card from someone else wants, until you say it's fine.
    var wants: (card: Card, words: String, isLink: Bool)?
    /// You're about to erase the whole notebook.
    var isBurning = false
    /// It was done while you were choosing something in the settings, so its answer waits below them.
    var isBelow = false
    /// When it last put on something else.
    var dressed = 0.0

    /// You're going on with something else, so the buttons of what it just made don't count anymore.
    func moveOn() { wants = nil; job = nil; learned = nil; offered = nil; shows = nil; news = ""; isBelow = false }
}

/// A place where the frog talks to you: Phota's own window, or right on top of the app you're in. It's the same frog, and
/// the same talk. The one you asked something last gets the answer.
protocol Host: AnyObject {
    var frog: Frog { get }
    var label: Label { get }
    var paper: Paper { get }
    var sounds: Sounds { get }
    var box: Jukebox { get }
    var froggy: Froggy { get }
    var talk: Talk { get }
    var now: Double { get }
    var typed: String { get set }
    /// Says something to someone who listens instead of looks.
    var say: (String) -> Void { get }

    /// Where the paper ends: just above its hat.
    var paperSpot: CGPoint { get }
    /// The paper has the floor.
    var isTalking: Bool { get }
    /// There are photos to look at, or there's music. Then a few words are enough.
    var isShowing: Bool { get }
    var canEat: Bool { get }
    /// The app you called it from, if that's another one.
    var whereYouAre: String? { get }

    func enterTalk()
    func leaveTalk()
    /// Whatever it was looking for itself doesn't matter anymore.
    func stopLooking()
    /// A few words on the label, for a moment.
    func mention(_ words: String, for seconds: Double)
    func photos(_ words: String) async -> [Int]?
    func showPhotos(_ found: [Int], called words: String)
    func openPhoto(_ i: Int)
    func putOn(_ song: Song) async -> Bool
    /// You're busy with something else, so nothing may pop up. What it finds waits on its paper.
    var isDiscreet: Bool { get }
    /// It's done, but you're busy with something else. True if this place has its own way of telling you.
    func endsQuietly(_ words: String) -> Bool
    /// What you typed, when you press return.
    func send(_ words: String)
    func write(_ text: String)
    /// You opened something, so you're somewhere else now.
    func hasOpened()
    func pressMore(_ button: String)
    /// A card went to the main menu. And all photos of a card.
    func hasKept(_ c: Card)
    /// The frog is off to do something, so the talk is over.
    func goodbye(_ words: String)
    func openPhotos(_ found: [Int], called words: String)
    func lookAtScreen() async -> Wire.Answer
    func typeHere(_ text: String) async -> Wire.Answer
    /// It uses your mouse and your keyboard, in any app. And it lets go of them.
    func useHands(_ input: JSON) async -> Wire.Answer
    func putDown()
    /// You're going to show it something, and it watches along.
    func teach(_ name: String)
    /// Something it saw doesn't belong to it.
    func crossOut(_ id: Int)
    /// You clicked a line, or a key, on a page of the first time.
    func pressSetup(row id: Int)
    func pressSetup(cap n: Int)
    /// A file for someone else, by whatever way you like. The rectangle is the button you pressed.
    func share(_ file: URL, _ from: CGRect)
    /// Things that need the wall, or what's on the main menu.
    func tidyPhotos()
    func showMemory()
    func openBooth()
    /// One of your photos, big enough to do something with.
    func best(_ i: Int) async -> CGImage?
}

extension Host {
    /// From now on the frog talks here.
    func listen(takingOver: Bool = false) {
        guard froggy.host !== self else { return }
        // The other one is still waiting for something? You've moved on.
        if !takingOver { froggy.interrupt() }
        froggy.host = self
        froggy.onWords = { [unowned self] t in
            talk.reply += t
            talk.doing = nil
            if paper.isCovered { paper.say(t) } else if paper.kind == .talk { paper.busy = nil; paper.say(t) }
        }
        froggy.onPart = { [unowned self] in if !talk.reply.isEmpty { talk.reply += "\n\n" }; paper.part() }
        froggy.onDoing = { [unowned self] d, words in
            // It works faster than you can look. So its hat stays on for a moment, and so do the words.
            if ![.thinking, .asking].contains(d) { talk.work = d; talk.worked = now }
            talk.doing = d
            if paper.kind == .talk { if d == .asking { paper.busy = nil } else if d != .thinking || paper.busy == nil { paper.busy = words } }
            let news = words.filter { !$0.isNumber }
            if !words.isEmpty, news != talk.told { talk.told = news; say(words) }
        }
        froggy.onDone = { [unowned self] in finished($0) }
        froggy.onRequest = { [unowned self] in showRequest() }
        froggy.onTool = { [unowned self] in await use($0, $1) }
    }

    /// What it wears for what it's doing.
    func workJob() -> Frog.Job? {
        if now < talk.bow { return .conjuring }
        guard froggy.isBusy, froggy.host === self, var doing = talk.doing else { return nil }
        if doing == .thinking { if now - talk.worked < 1.5, let work = talk.work { doing = work } else if paper.busy?.isEmpty == false { paper.busy = "" } }
        if doing == .thinking, talk.trick != nil { return .conjuring }
        return Self.wear(doing)
    }
    static func wear(_ doing: Froggy.Doing) -> Frog.Job? { switch doing { case .thinking: .thinking; case .searching: .searching; case .reading: .reading; case .surfing: .surfing; case .building: .building; case .writing: .writing; case .asking: .asking; case .music: nil } }

    /// It doesn't change its clothes ten times a second.
    func dress(for job: Frog.Job?) {
        if job != frog.job, job == nil || job == .asking || now - talk.dressed > 0.6 { frog.job = job; talk.dressed = now }
    }

    // MARK: Talking

    /// Your words go to the frog. Or the trick you want, or something longer that you don't have to read.
    func askFrog(_ words: String, doing trick: Trick? = nil, telling more: String? = nil) {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        stopLooking()
        typed = ""
        if trick == nil, more == nil, Mind.isPage(words) { return showSettings() }
        if trick == nil, more == nil, obey(words) { return }
        guard froggy.notebook.hasYes else { talk.waiting = words; return showTerms() }
        // The card is right here, so there's nothing to think about.
        if Self.isKeep(words), let c = talk.card ?? shelf.loose, !c.isKept, keep(c) { return }
        if Self.isBack(words), let c = shelf.gone?.card, keep(c) { return }
        if trick == nil, more == nil, isAboutTricks(words) { return }
        let trick = trick ?? (more == nil ? tricks.called(words)?.trick : nil)
        listen()
        enterTalk()
        if !paper.isOpen || paper.kind != .talk { sounds.paper(true) }
        uncover()
        paper.open(.talk, from: paperSpot)
        paper.begin(words)
        sounds.ask()
        frog.hop(height: 12)
        talk.reply = ""; talk.question = words; talk.work = nil
        talk.trick = trick
        Growth.did(.asked)
        froggy.ask(more ?? words, with: talk.fed, from: whereYouAre, about: talk.about, after: talk.news, doing: trick)
        talk.fed = []; talk.about = nil; talk.card = nil; talk.isHome = false; talk.moveOn()
    }

    private func finished(_ trouble: Froggy.Trouble?) {
        talk.doing = nil
        let isBelow = trouble == nil && paper.isCovered
        if !isBelow { uncover() }
        paper.busy = nil
        putDown()
        // It asked you something, and you stopped it instead.
        if froggy.requests.isEmpty, paper.foot?.buttons.contains(where: { $0.id == "yes" }) == true { paper.foot = nil }
        let words = talk.reply.trimmingCharacters(in: .whitespacesAndNewlines), trick = talk.trick
        talk.trick = nil
        if let trouble { return complain(trouble) }
        if let trick, !froggy.isCut, tricks.trick(trick.id) != nil { bow(after: trick) }
        if isBelow { talk.isBelow = true; return mention("my answer is ready", for: 5) }
        if !isTalking, endsQuietly(words) { return }
        say(words)
        // The music is on, or the photos are there. Then a few words on its label will do.
        if !isTalking {
            let plain = words.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            // With the music on or photos to look at, the first sentence is enough.
            let first = plain.split(separator: "\n").first.map { l in l.firstRange(of: #/[.!?] /#).map { String(l[..<$0.lowerBound]) + String(l[$0.lowerBound]) } ?? String(l) } ?? ""
            if plain.count <= 64, !plain.contains("\n") { mention(plain, for: 7) } else if first.count <= 64, isShowing || talk.isHome { mention(first, for: 7) } else if !words.isEmpty, !talk.isHome {
                enterTalk(); paper.open(.talk, from: paperSpot); paper.begin(talk.question); paper.busy = nil; paper.say(words)
            }
        } else if words.isEmpty, paper.isEmpty, talk.card == nil { paper.say("okay.") }
        offer()
    }

    private func complain(_ t: Froggy.Trouble) {
        frog.play(.no)
        if !isTalking { enterTalk(); paper.open(.talk, from: paperSpot) }
        paper.part()
        var button: Paper.Button?
        switch t {
        case .notInstalled: paper.say("i think with claude code, and i can't find that on this mac yet."); button = .init(id: "get", title: "get claude code", isMain: true)
        case .signedOut: paper.say("claude code isn't signed in. sign in once in the terminal, and then ask me again."); button = .init(id: "sign in", title: "open the terminal", isMain: true)
        case .offline: paper.say("i can't reach claude. is the internet on?")
        case .noModel: paper.say("your claude plan doesn't have the model you chose for me. pick another one?"); button = .init(id: "settings", title: "settings", isMain: true)
        case .usedUp(let until): paper.say("your claude limit is used up for now." + (until.map { " it's back " + ($0.timeIntervalSinceNow < 72000 ? "at " + $0.formatted(date: .omitted, time: .shortened).lowercased().replacingOccurrences(of: "\u{202F}", with: " ") : "on " + $0.formatted(.dateTime.weekday(.wide).hour().minute())) + "." } ?? "") + " photos and music still work.")
        case .other(let what): paper.say(what.isEmpty ? "i lost my train of thought. can you ask me that again?" : "something went wrong: " + what)
        }
        if let button { paper.foot = .init(buttons: [button]) }
    }

    // MARK: May I?

    private func showRequest() {
        uncover()
        guard let r = froggy.requests.first else { paper.foot = nil; return }
        if !isTalking { enterTalk() }
        if !paper.isOpen || paper.kind != .talk { paper.open(.talk, from: paperSpot) }
        paper.foot = .init(title: r.title, words: r.words, detail: r.detail, buttons: [.init(id: "yes", title: "yes", isMain: true), .init(id: "no", title: "no")])
        paper.knock(-40)
        sounds.may()
        say(r.title + " " + r.words)
    }

    func decide(_ yes: Bool) {
        guard !froggy.requests.isEmpty else { return }
        sounds.answer(yes)
        paper.foot = nil
        if !yes { frog.play(.no) }
        froggy.decide(yes)
    }

    // MARK: Your yes

    /// What it does and what it doesn't, before it does any of it.
    var terms: [Paper.Block] {
        [
            .title("let me get to know you"),
            .text("say yes once, and i'll go through **this whole mac** in the background: your folders, documents, projects and apps. so i learn how you work and what you like."),
            .gap(3),
            .heading("where it goes"),
            .text("i think with claude code, with your own claude login. so what i read goes to anthropic, and it counts toward your claude limits. what i learn, i write in **my notebook**, on this mac. you can read it, erase it, or stop me, whenever you want."),
            .gap(3),
            .heading("what i never do"),
            .text("- open passwords, keys, mail, messages or your browser\n- look at your photos or your screen, unless you ask\n- change, delete or send anything of yours without asking you first"),
            .gap(3),
            .small("macos may ask if phota can open a folder. that's me."),
        ]
    }

    func showTerms() {
        enterTalk()
        sounds.paper(true)
        paper.open(.terms, from: paperSpot, terms, foot: .init(buttons: [.init(id: "agree", title: "yes, learn my mac", isMain: true), .init(id: "leave", title: "not now")]))
        say("Let me get to know you. Read this first.")
    }

    private func agree() {
        froggy.notebook.sayYes()
        sounds.answer(true)
        frog.play(.wake)
        froggy.learner.start()
        if let words = talk.waiting { talk.waiting = nil; return askFrog(words) }
        paper.open(.talk, from: paperSpot)
        paper.begin("yes, learn my mac")
        paper.busy = nil
        paper.say("thank you! i'll look around quietly, you won't notice a thing. my notebook is on your desk, so you can always see what i wrote.\n\nask me something in the meantime. **find a file**, **play a song**, or **make me a little website**. anything goes.")
    }

    // MARK: The notebook

    func showBook() {
        guard froggy.notebook.hasYes else { return showTerms() }
        let isNew = !(isTalking && paper.isOpen && paper.kind == .book), notebook = froggy.notebook, count = notebook.notes.count
        enterTalk()
        if isNew { sounds.paper(true) }
        let status: String = switch froggy.learner.state {
        case .looking: "looking around"
        case .learning(let what): "learning: " + what
        case .paused: "i stopped learning"
        case .tired: "resting, to save your claude limits"
        case .off, .resting: "\(count) \(count == 1 ? "note" : "notes")"
        }
        var blocks: [Paper.Block] = [.title("what i know about you"), .small(status), .gap(4)]
        let plans = planBlocks
        blocks += plans
        if count == 0, plans.isEmpty { blocks.append(.text("nothing yet. i'm just getting started.")) }
        let names: [Notebook.Page: String] = [.you: "you", .likes: "what you like", .work: "your work", .projects: "your projects", .mac: "your mac"]
        for page in Notebook.Page.allCases {
            let notes = notebook.notes(on: page)
            if notes.isEmpty { continue }
            blocks += [.gap(4), .heading(names[page]!)] + notes.map { .note($0.id, $0.text) }
        }
        let foot: Paper.Foot = talk.isBurning
            ? .init(title: "erase all \(count) notes?", detail: "i won't know you anymore, and i stop everything i do for you. you can always say yes again.", buttons: [.init(id: "burn", title: "erase everything"), .init(id: "keep", title: "keep them", isMain: true)])
            : .init(buttons: [notebook.isPaused ? .init(id: "learn", title: "go on learning", isMain: true) : .init(id: "pause", title: "stop learning"), .init(id: "erase", title: "erase everything"), .init(id: "leave", title: "close")])
        paper.open(.book, from: paperSpot, blocks, foot: foot)
        if isNew { say("Notebook. \(count) notes") }
    }

    // MARK: Buttons

    func press(button id: String) {
        if press(plan: id) || press(trick: id) || press(new: id) { return }
        switch id {
        case "yes": decide(true)
        case "no": decide(false)
        case "agree": agree()
        case "leave": if uncover() { sounds.paper(false) } else { leaveTalk() }
        case "pause": sounds.button(); froggy.learner.pause(true); showBook()
        case "learn": sounds.button(); froggy.learner.pause(false); showBook()
        case "erase": sounds.button(); talk.isBurning = true; showBook()
        case "keep": sounds.button(); talk.isBurning = false; showBook()
        case "burn":
            talk.isBurning = false
            froggy.learner.stop(); froggy.forgetTalk(); jobs.clear(); tricks.clear(); froggy.notebook.burn(); try? FileManager.default.removeItem(at: froggy.memory)
            sounds.reset(); frog.play(.no)
            leaveTalk()
        case "get": launch(URL(string: "https://claude.com/claude-code")!)
        case "sign in": Task { if let p = await Froggy.program() { _ = try? await NSWorkspace.shared.open([p], withApplicationAt: URL(filePath: "/System/Applications/Utilities/Terminal.app"), configuration: .init()) } }
        case "settings": sounds.button(); showSettings()
        case "usual-mind": forgetSettings()
        case "keep-card": if let c = talk.card { paper.foot = nil; if !keep(c) { offer() } }
        case "renew-card": if let c = talk.card { renew(c) }
        case "take-off": if let c = talk.card { takeOff(c) }
        default: pressMore(id)
        }
    }

    func clickPaper(_ p: CGPoint) {
        switch paper.hit(p) {
        case .button(let id): press(button: id)
        case .thing(let n): openThing(n)
        case .card(let n, let hit): press(paper.card(n), hit)
        case .note(let id): erase(note: id, at: p)
        case .row(let id): press(row: id, at: p)
        case .cap(let n): press(cap: n)
        case .paper: break
        case nil:
            if newsLine != nil, !froggy.isBusy, frog.contains(p) || label.frame.contains(p) { showNews() } else if frog.contains(p) { frog.play(.croak); sounds.croak() } else if paper.kind == .settings, !label.frame.contains(p) { press(button: "leave") } else if !froggy.isBusy, !label.frame.contains(p) { leaveTalk() }
        }
    }

    /// On the cross. The ones below zero are things it does for you.
    func erase(note id: Int, at p: CGPoint) {
        guard paper.isOnCross(p) else { return }
        if paper.kind == .saw { sounds.erase(); return crossOut(id) }
        if id < 0 { jobs.remove(-id) } else { froggy.notebook.erase(id) }
        sounds.erase()
    }

    func openThing(_ n: Int) {
        guard paper.things.indices.contains(n) else { return }
        let t = paper.things[n]
        sounds.choose(n, 3)
        if let photo = t.photo { openPhoto(photo) } else if let path = t.path { launch(URL(filePath: path)) } else if let link = t.link { launch(link) }
    }

    /// The file under the pointer, so you can drag it to another app.
    func file(at p: CGPoint) -> String? { if isTalking, case .thing(let n) = paper.hit(p) { paper.things[n].path } else { nil } }

    // MARK: The keyboard

    /// True if the key meant something.
    func talkKey(_ code: UInt16, _ text: String, _ isLetter: Bool) -> Bool {
        let isAsking = paper.foot?.buttons.contains { $0.id == "yes" } ?? false
        switch code {
        case 53 where typed.isEmpty && paper.isOpen && paper.kind == .settings: press(button: "leave")
        case 53:
            if !typed.isEmpty { typed = ""; sounds.erase(); if !paper.isOpen { leaveTalk() } } else if froggy.isBusy { froggy.interrupt(); sounds.answer(false) } else { leaveTalk() }
        case 36, 76: if !typed.isEmpty { send(typed) } else if paper.kind == .saw, paper.isOpen { press(button: "learn-it") } else if paper.kind == .settings, paper.isOpen { press(button: "leave") } else if paper.kind == .terms, paper.isOpen { return true }
        case 51:
            guard !typed.isEmpty else { return true }
            write(String(typed.dropLast()))
        case 125, 126: paper.scroll(by: code == 125 ? -48 : 48)
        case _ where isAsking && typed.isEmpty && ["y", "n"].contains(text.lowercased()): decide(text.lowercased() == "y")
        default:
            guard isLetter, !(typed.isEmpty && text == " ") else { return false }
            write(typed + text)
        }
        return true
    }

    // MARK: Food

    /// You drop files on it, or paste them. It eats them, and wants to know what to do.
    func feed(_ paths: [String]) {
        guard !paths.isEmpty, canEat else { return }
        // A present from someone else.
        if paths.count == 1, let card = Swap.words(in: paths[0]) { return receive(card) }
        guard froggy.notebook.hasYes else { return showTerms() }
        enterTalk()
        paper.open(.talk, from: paperSpot)
        paper.begin(paths.count == 1 ? "this is for you" : "these \(paths.count) are for you")
        paper.busy = nil
        talk.fed += paths
        paper.show(paths.prefix(8).map(thing), from: CGPoint(x: frog.ground.x, y: 0))
        paper.say(["yum. what shall i do with it?", "tasty! what do you want to know?", "mm. and now?"][paths[0].count % 3])
        frog.play(.gulp); sounds.gulp(3)
    }

    func showFiles(_ paths: [String]) { paper.show(paths.prefix(8).map(thing), from: frog.mouth()) }

    private func thing(_ path: String) -> Paper.Thing {
        let day = Files.about(path).map { f in
            let c = Calendar.current
            return c.isDateInToday(f.changed) ? "today" : c.isDateInYesterday(f.changed) ? "yesterday" : f.changed.formatted(.dateTime.day().month(.abbreviated).year()).lowercased()
        }
        return Paper.Thing(path: path, link: nil, name: Files.name(path), note: day ?? "")
    }

    // MARK: Its tools

    private func use(_ name: String, _ input: JSON) async -> Wire.Answer {
        // It has something to show you, so the settings make room.
        if ["show", "find_photos", "make_card", "learn_trick", "watch_me"].contains(name) { uncover() }
        switch name {
        case "show":
            let all = input["things"].list.compactMap(\.text)
            var good: [Paper.Thing] = [], missing: [String] = []
            for t in all.prefix(10) {
                if t.hasPrefix("http"), let url = URL(string: t) { good.append(.init(path: nil, link: url, name: (url.host() ?? t).replacingOccurrences(of: "www.", with: ""), note: url.path().count > 1 ? url.lastPathComponent : "")); continue }
                let p = froggy.manners.full(t)
                if FileManager.default.fileExists(atPath: p), !froggy.manners.isSecret(p) { good.append(thing(p)) } else { missing.append(t) }
            }
            guard !good.isEmpty else { return .no("None of those exist. Use find_files to get the exact path.") }
            if !isDiscreet {
                if !isTalking { enterTalk(); paper.open(.talk, from: paperSpot) }
                frog.play(.spit); sounds.cards(good.count)
            }
            paper.show(good, from: frog.mouth())
            return .said("On the screen: \(good.count)." + (missing.isEmpty ? "" : " These don't exist: " + missing.joined(separator: ", ")))

        case "find_photos":
            let words = input["words"].text ?? ""
            guard let found = await photos(words) else { return .no("The photos aren't ready yet. They need a moment after the first start.") }
            guard !found.isEmpty else { return .said("No photos of that.") }
            let most = max(1, Int(input["most"].number ?? Double(found.count)))
            showPhotos(Array(found.prefix(most)), called: words)
            return .said("\(found.count) photos and videos\(most < found.count ? ", and the best \(most) are on the screen" : ""). The user sees them on the screen now, you can't see them yourself. One short line from you is enough.")

        case "play":
            guard box.isThere else { return .no("There's no Spotify or Music on this Mac.") }
            let words = input["song"].text ?? ""
            do {
                guard let song = try await SongSearch.look(words).first else { return .no("Never heard of it. Try the exact title and artist.") }
                guard !song.ids.isEmpty else { box.search(song); return .said("Spotify is open with a search for \(song.title) by \(song.artist). The user has to press play there.") }
                let isOn = await putOn(song)
                return isOn ? .said("Playing \(song.title) by \(song.artist).") : .no(box.isDenied ? "macOS doesn't let Phota control the music app. The user can change that in System Settings, Privacy & Security, Automation." : "That one won't play.")
            } catch { return .no("Can't search for songs right now.") }

        case "music":
            guard box.isThere else { return .no("There's no Spotify or Music on this Mac.") }
            switch input["what"].text ?? "" {
            case "play": box.tell(.play)
            case "pause": box.tell(.pause)
            case "next": box.tell(.next)
            case "back": box.tell(.back)
            case "louder": box.tell(.volume(clamp(box.volume + 15, 0, 100)))
            case "softer": box.tell(.volume(clamp(box.volume - 15, 0, 100)))
            case "volume": box.tell(.volume(clamp(input["volume"].number ?? box.volume, 0, 100)))
            case "shuffle": box.tell(.shuffle(!box.status.isShuffling))
            default: return .said(box.song.map { "\(box.isPlaying ? "Playing" : "Paused"): \($0.title) by \($0.artist). Volume \(Int(box.volume))." } ?? "It's quiet.")
            }
            return .said("Done.")

        case "make_card": return await makeCard(input)
        case "keep_card": return keepCard(input)
        case "remove_card": return removeCard(input)
        case "see_cards": return shelf.told(input["number"].number.map { Int($0) })
        case "see_calendar": return await seeCalendar(input)
        case "add_to_calendar": return await addToCalendar(input)
        case "photo_booth": return await developPhoto(input)
        case "do_later": return await doLater(input)
        case "learn_trick": return await learnTrick(input)
        case "do_trick": return doTrick(input)
        case "see_tricks": return seeTricks()
        case "forget_trick": return forgetTrick(input)
        case "watch_me":
            talk.shows = Trick.tidy(input["name"].text ?? "")
            return .said("Below your words is a button now: watch me. When they press it, you look along until they're done. Say one short line, and stop.")
        case "open": return await open(input["what"].text ?? "")
        case "look_at_screen": return await lookAtScreen()
        case "type_here": return await typeHere(input["text"].text ?? "")
        case "use_mac": return await useHands(input)
        default: return .no("There's no tool like that.")
        }
    }

    // MARK: Opening things

    fileprivate func launch(_ url: URL) {
        #if DEBUG
        // A test doesn't open things on a real screen.
        if UserDefaults.standard.string(forKey: "film") != nil || UserDefaults.standard.string(forKey: "home") != nil { return }
        #endif
        NSWorkspace.shared.open(url)
        hasOpened()
    }

    private func isProgram(_ p: String, _ f: Files.Found) -> Bool { !f.isFolder && FileManager.default.isExecutableFile(atPath: p) || ["command", "sh", "tool", "pkg", "scpt", "workflow", "terminal"].contains((p as NSString).pathExtension.lowercased()) }

    /// Something on a card that you clicked: a link, an app or a file.
    func follow(_ what: String) async {
        if let url = URL(string: what), ["http", "https"].contains(url.scheme) { return launch(url) }
        if !what.contains("/") {
            guard let app = await froggy.files.find(what.replacingOccurrences(of: ".app", with: ""), kind: "app", most: 1).first else { frog.play(.no); return mention("i can't find that", for: 3) }
            return launch(URL(filePath: app.path))
        }
        let p = froggy.manners.full(what)
        guard let f = Files.about(p), !froggy.manners.isSecret(p) else { frog.play(.no); return mention("it isn't there anymore", for: 3) }
        // A program doesn't start from a card. You get to see where it is.
        launch(isProgram(p, f) ? URL(filePath: (p as NSString).deletingLastPathComponent) : URL(filePath: p))
    }

    private func open(_ what: String) async -> Wire.Answer {
        if what.hasPrefix("http") || (!what.contains("/") && !what.contains(" ") && what.contains(".") && URL(string: "https://" + what)?.host() != nil && !what.hasSuffix(".app")) {
            guard let url = URL(string: what.hasPrefix("http") ? what : "https://" + what), ["http", "https"].contains(url.scheme) else { return .no("That's not a link.") }
            // A plain address is fine. One with a lot in it could carry something away.
            if url.query() != nil || url.fragment() != nil || url.path().count > 60, !(await froggy.ask4("may i open this page?", what)) { return .no("The user said no.") }
            launch(url)
            return .said("Opened in the browser.")
        }
        if !what.contains("/") {
            guard let app = await froggy.files.find(what.replacingOccurrences(of: ".app", with: ""), kind: "app", most: 1).first else { return .no("There's no app called that.") }
            launch(URL(filePath: app.path))
            return .said("Opened \((app.path as NSString).lastPathComponent).")
        }
        let p = froggy.manners.full(what)
        guard let f = Files.about(p) else { return .no("That doesn't exist.") }
        guard !froggy.manners.isSecret(p) else { return .no(Manners.keepsOut) }
        // Opening a program is running it.
        if isProgram(p, f), !(await froggy.ask4("may i run this?", froggy.short(p))) { return .no("The user said no.") }
        launch(URL(filePath: p))
        return .said("Opened.")
    }
}
