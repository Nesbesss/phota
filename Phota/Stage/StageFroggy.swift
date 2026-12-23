import AppKit

/// The part of the show that's about Froggy agent: you ask something, it goes to work, and talks to you on its paper.
extension Stage: Host {
    var isTalking: Bool { scene == .talk }
    var isShowing: Bool { scene == .wall || box.isPlaying }
    var canEat: Bool { [.menu, .songs, .wall, .talk].contains(scene) && preview.item == nil }
    var whereYouAre: String? { nil }

    /// Where the paper ends: just above its hat.
    var paperSpot: CGPoint { CGPoint(x: perch.x, y: (scene == .setup ? setup.pond.rest.y : perch.y) - 104) }
    /// Next to the notebook. If you put a card there, somewhere else.
    var hatPlace: CGPoint {
        let usual = CGPoint(x: Style.margin + Book.size.width + 26 + TopHat.size.width / 2, y: size.height - 24 - TopHat.size.height / 2)
        guard !desk.has("hat") else { return desk.place("hat", usual: usual, size: TopHat.size) }
        let mine = CGRect(x: usual.x - TopHat.size.width / 2, y: usual.y - TopHat.size.height / 2, width: TopHat.size.width, height: TopHat.size.height), cards = froggy.shelf.others(nil)
        guard cards.contains(where: { $0.intersects(mine) }) || desk.has("book") && CGRect(x: bookPlace.x - 40, y: bookPlace.y - 44, width: 80, height: 88).intersects(mine) else { return usual }
        return desk.free(TopHat.size, near: usual, avoiding: taken(withHat: false) + cards)
    }
    var bookPlace: CGPoint { desk.place("book", usual: CGPoint(x: Style.margin + Book.size.width / 2, y: size.height - 24 - Book.size.height / 2), size: Book.size) }
    /// In the top left corner, right above the notebook. If something of yours lies there, as close to it as possible.
    var cogPlace: CGPoint {
        let usual = CGPoint(x: Style.margin + Book.size.width / 2, y: Style.margin + Cog.size.height / 2)
        guard !desk.has("cog") else { return desk.place("cog", usual: usual, size: Cog.size) }
        func around(_ p: CGPoint, _ s: CGSize) -> CGRect { CGRect(x: p.x - s.width / 2, y: p.y - s.height / 2, width: s.width, height: s.height) }
        let mine = around(usual, Cog.size), others = froggy.shelf.others(nil) + [around(bookPlace, Book.size)] + (hat.isOpen ? [around(hat.place, TopHat.size)] : [])
        guard others.contains(where: { $0.intersects(mine) }) else { return usual }
        return desk.free(Cog.size, near: usual, avoiding: taken(withHat: hat.isOpen, withCog: false) + froggy.shelf.others(nil))
    }

    func setUpFroggy() {
        listen()
        froggy.notebook.onChange = { [unowned self] note in
            if note != nil { book.jot(); if scene == .menu { sounds.scribble() } }
            if scene == .talk, paper.isOpen, paper.kind == .book { showBook() }
        }
        froggy.shelf.desk = desk
        Lyrics.shared.playing = { [unowned self] in (box.song, box.position) }
        froggy.shelf.find = { [unowned self] in await photos($0) }
        froggy.shelf.picture = { [unowned self] i in
            guard let image = await picture(i) else { return nil }
            return renderer.texture(Decode.pixels(image, width: image.width, height: image.height), width: image.width, height: image.height).map { ($0, Double(image.width) / Double(image.height)) }
        }
        froggy.shelf.onChange = { [unowned self] in if scene == .menu { layCards() } }
        froggy.shelf.onRing = { [unowned self] in ring($0) }
        Agenda.shared.onSoon = { [unowned self] e, m in soon(e, m) }
        updater.onChange = { [unowned self] in updateChanged(); redraw() }
        focus.onPhase = { [unowned self] in focusChanged($0) }
        frog.onTurn = { [unowned self] in sounds.wakeUp(); sounds.bloom(2) }
        frog.onGrown = { [unowned self] age in guard [.menu, .talk, .wall, .songs].contains(scene) else { return }; sounds.tada(); frog.hop(height: 40); mention(Growth.words(age), for: 6); say(Growth.words(age)) }
        froggy.shelf.onTurn = { [unowned self] in sounds.turned($0) }
        froggy.tricks.onChange = { [unowned self] in showHat() }
        froggy.jobs.onNews = { [unowned self] in bring() }
        froggy.jobs.onChange = { [unowned self] in if scene == .talk, paper.isOpen, paper.kind == .book { showBook() } }
        Task { try? await Task.sleep(for: .seconds(3)); froggy.jobs.start() }
        paper.photos = { [unowned self] in froggy.shelf.photos($0, $1) }
        froggy.learner.onChange = { [unowned self] in if scene == .talk, paper.isOpen, paper.kind == .book { showBook() } }
        paper.onLetter = { [unowned self] in sounds.talk($0) }
        frog.onHit = { [unowned self] in if scene == .talk { sounds.hammer() } }
        #if DEBUG
        if UserDefaults.standard.string(forKey: "film") != nil, !UserDefaults.standard.bool(forKey: "learn") { return }
        #endif
        // It goes on where it stopped, once everything has calmed down.
        Task { try? await Task.sleep(for: .seconds(8)); froggy.learner.start() }
    }

    // MARK: Is it for the frog?

    private static let openers: Set<String> = [
        "what", "what's", "whats", "who", "who's", "whose", "how", "how's", "why", "when", "when's", "where", "where's", "which", "can", "could", "would", "will", "should", "do", "does", "did", "is", "are", "am", "was", "were", "have", "has",
        "tell", "help", "make", "build", "create", "write", "draft", "draw", "design", "code", "open", "close", "start", "launch", "run", "delete", "remove", "throw", "move", "rename", "copy", "clean", "organize", "organise", "sort", "tidy", "summarize", "summarise", "explain", "every", "each", "tomorrow", "tonight", "when", "if", "while", "notify", "warn", "alert", "wake", "elke", "iedere", "morgen", "vanavond", "als", "waarschuw", "herinner",
        "translate", "calculate", "compare", "check", "read",
        "remember", "remind", "forget", "learn", "think", "plan", "google", "hi", "hey", "hello", "yo", "thanks", "thank", "good", "froggy", "frog", "please", "i", "i'm", "im", "let", "let's", "lets", "send", "schedule", "download", "install", "fix", "turn", "set", "put", "add", "save", "keep", "pin", "undo", "bring", "weather", "forecast", "timer", "countdown", "track", "change", "update", "convert", "count",
        "wat", "wie", "hoe", "waarom", "wanneer", "waar", "welke", "kun", "kan", "maak", "schrijf", "zoek", "vertel", "hoi", "hallo", "ik", "onthoud", "verwijder", "bewaar", "weer", "zet",
    ]
    private static let seekers: Set<String> = ["find", "show", "see", "get", "search", "look", "give", "vind", "laat"]
    private static let papers: Set<String> = ["card", "cards", "widget", "widgets", "plan", "plans", "reminder", "reminders", "weather", "forecast", "file", "files", "document", "documents", "doc", "docs", "pdf", "pdfs", "folder", "folders", "app", "apps", "invoice", "invoices", "letter", "letters", "note", "notes", "project", "projects", "spreadsheet", "presentation", "contract", "recipe", "cv", "resume", "web", "online", "internet", "website", "download", "downloads", "bestand", "map"]
    private static let pictures: Set<String> = ["photo", "photos", "picture", "pictures", "pic", "pics", "video", "videos", "image", "images", "screenshot", "screenshots", "selfie", "selfies", "gif", "gifs", "clip", "clips", "foto", "foto's"]

    /// Something to do with its hands: "book the room", "fill this in". A book on a table is a photo.
    private static let doers: Set<String> = ["book", "order", "buy", "reserve", "rent", "fill", "click", "press", "tap", "type", "paste", "reply", "respond", "answer", "post", "upload", "submit", "sign", "log", "go", "enter", "select", "choose", "pick", "switch", "finish", "pay", "apply", "register", "use", "invite", "share", "quit", "mute", "enable", "disable", "scroll", "boek", "bestel", "koop", "reserveer", "vul", "klik", "druk", "typ", "plak", "beantwoord", "ga", "kies", "betaal", "gebruik", "log", "meld", "annuleer", "doe", "schakel", "upload"]
    private static let objects: Set<String> = ["the", "a", "an", "my", "this", "that", "these", "those", "it", "me", "us", "him", "her", "them", "everything", "all", "to", "in", "out", "off", "into", "up", "one", "two", "de", "het", "een", "mijn", "dit", "dat", "deze", "die", "me", "mij", "alles", "naar", "op", "uit", "aan", "af"]
    private static let callers: Set<String> = ["text", "mail", "email", "message", "call", "dm", "app", "bel", "sms", "stuur"]
    private static let places: Set<String> = ["on", "in", "at", "with", "from", "of", "and", "box", "center", "centre", "app", "by", "op", "met", "van", "en"]

    /// "Beach" is about photos. "What's in my downloads" is a question for the frog.
    static func isForFrog(_ text: String) -> Bool {
        let words = text.lowercased().split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!\"“”()")) }
        guard let first = words.first else { return false }
        let rest = words.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "?")) }, hasPictures = rest.contains(where: Stage.pictures.contains)
        // "A card with my cat's photos" is something to make.
        if words.count > 2, rest.prefix(3).contains(where: { ["card", "widget", "kaart", "kaartje"].contains($0) }), ["a", "an", "one", "another", "new", "the", "that", "this", "my", "make", "put", "save", "keep", "pin", "show", "change", "remove", "delete", "een", "maak", "bewaar"].contains(first) { return true }
        if words.count > 2, ["card", "widget", "kaart", "kaartje"].contains(first), ["with", "for", "about", "that", "of", "met", "voor", "over"].contains(words[1]) { return true }
        if first == "watch", words.count > 2, !["on", "with", "in", "and"].contains(words[1]), !hasPictures { return true }
        // "At five, remind me to go."
        let whole = words.joined(separator: " ")
        if !hasPictures, ["remind me", "tell me", "let me know", "warn me", "wake me", "make me"].contains(where: whole.contains) { return true }
        if !hasPictures, words.count > 1, Stage.doers.contains(first), Stage.objects.contains(rest[1]) || ["click", "klik"].contains(first) && ["on", "op"].contains(rest[1]) { return true }
        // "Mail mila that i'm late."
        if !hasPictures, words.count > 2, Stage.callers.contains(first), !Stage.places.contains(rest[1]) { return true }
        // "Stop the morning card", but not "stop sign".
        if ["stop", "cancel"].contains(first), words.count > 2, ["the", "my", "that", "this", "all", "making", "watching", "reminding", "telling"].contains(words[1]), !hasPictures { return true }
        if first == "my", rest.count == 2, ["plans", "reminders", "cards"].contains(rest[1]) { return true }
        // Photos are found right here, and quicker.
        if hasPictures, Stage.seekers.contains(first) || ["where", "which", "can"].contains(first) { return false }
        if text.contains("?") { return true }
        if Stage.seekers.contains(first) { return rest.contains(where: Stage.papers.contains) || (words.count > 7 && !hasPictures) }
        return (Stage.openers.contains(first) && (words.count > 1 || text.hasSuffix(" ") || first.count > 2)) || (words.count > 7 && !hasPictures)
    }

    /// "Photos of the beach", and nothing more complicated than that.
    static func isForPhotos(_ text: String) -> Bool {
        let words = text.lowercased().split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?\"“”()")) }
        guard let first = words.first, words.count <= 14 else { return false }
        return words.contains(where: pictures.contains) && (seekers.contains(first) || pictures.contains(first) || ["where", "which", "my", "all", "a", "the", "waar", "welke", "mijn", "alle", "een"].contains(first))
    }

    /// It could still become a question.
    static func isMaybeForFrog(_ text: String) -> Bool { !text.contains(" ") && Stage.openers.contains { $0.hasPrefix(text.lowercased()) } }

    // MARK: Talking

    /// Everything makes room for the paper.
    func enterTalk() {
        guard scene != .talk else { return }
        menu.close()
        leaveSongsQuietly()
        if !wall.isEmpty { wall.arrange([], in: area, scale: scale, wanted: nil) }
        deck.close(); book.close(); cog.close()
        backToPerch()
        go(.talk)
        paper.resize(size, anchor: paperSpot)
    }

    /// You're typing something for the frog. It gets ready to listen.
    func ponder(_ text: String, now isNow: Bool) {
        typed = text
        asking?.cancel()
        if scene != .talk { enterTalk() }
        froggy.wakeUp()
        hint = trickHint(text) ?? "return"
        if isNow { askFrog(text) }
    }

    func leaveTalk() {
        if dinner.isAsking { return stopAsking() }
        if froggy.isBusy { froggy.interrupt() }
        // A card you were looking at goes back to its place.
        if let c = talk.card, c.isKept, paper.isOpen, let r = paper.frame(of: c) { coming = (c, CGPoint(x: r.midX, y: r.midY)); paper.gone = c }
        talk.card = nil; talk.about = nil; talk.moveOn()
        talk.isBurning = false; talk.waiting = nil; talk.fed = []; typed = ""
        paper.close()
        sounds.paper(false)
        showMenu()
    }

    /// What you type while it's talking is for the frog. Before that, it can still become something else.
    func write(_ text: String) {
        if paper.isOpen {
            if text.count < typed.count { sounds.erase() } else { sounds.type() }
            typed = text; hint = trickHint(text) ?? "return"
            froggy.wakeUp()
        } else if text.isEmpty { typed = ""; leaveTalk() } else { ask(text) }
    }

    /// Longer texts come from somewhere else. Those are always for the frog.
    func paste(_ text: String) {
        guard [.menu, .wall, .talk, .songs].contains(scene), preview.item == nil else { return }
        if scene == .talk || text.count > 60 { if scene != .talk { ponder(typed + text, now: false) } else { typed += text; hint = "return"; sounds.type() } } else if scene == .menu { menu.close(); book.close(); cog.close(); go(.wall); ask(text) } else { ask(typed + text) }
    }

    // MARK: What it does here

    func stopLooking() { asking?.cancel() }
    func mention(_ words: String, for seconds: Double) { notice = (words, now + seconds) }
    func showPhotos(_ found: [Int], called words: String) { paper.close(); show(found, called: words) }
    func openPhoto(_ i: Int) {}
    func putOn(_ song: Song) async -> Bool { paper.close(); showMenu(); return await play(song) }
    func hasOpened() {}
    var isDiscreet: Bool { false }
    func endsQuietly(_ words: String) -> Bool { false }
    func send(_ words: String) { askFrog(words) }
    func openPhotos(_ found: [Int], called words: String) { showAll(found, called: words) }

    func goodbye(_ words: String) { leaveTalk(); mention(words, for: 2) }

    // MARK: News

    /// You're here, and it has something for you. It holds on to it until you've seen it.
    func bring() -> Bool {
        guard [.menu, .wall, .songs, .talk].contains(scene), since > 1.2, !focus.isNapping, grip == nil, typed.isEmpty, !froggy.isBusy, let line = newsLine else { return false }
        newsAt = now
        sounds.news()
        if scene == .menu { frog.play(.wake); if !frog.isAloft { frog.hop(height: 34) } } else { notice = (line, now + 12) }
        say(line)
        return true
    }

    /// The cards it made while you were away get turned over, one by one. True if you don't have to do anything for the rest.
    private func unwrap() {
        guard scene == .menu, jobs.presence.isHere else { return }
        if since > 1, froggy.shelf.unwrap() { if !frog.isAloft { frog.hop(height: 30) }; newsAt = now }
        // A few words about a card you're looking at. That's all there was to it.
        if since > 9, now - newsAt > 9, let n = jobs.unread.first(where: { $0.words.count <= 64 && $0.file == nil && $0.card.flatMap(froggy.shelf.card)?.isKept == true && $0.isTold }) { jobs.read([n.id]) }
    }

    // MARK: Cards

    /// It flies home from wherever it was, and you see where it ends up.
    func hasKept(_ c: Card) {
        coming = (c, paper.isOpen ? paper.frame(of: c).map { CGPoint(x: $0.midX, y: $0.midY) } ?? frog.mouth() : frog.mouth())
        talk.isHome = true
        typed = ""
        if paper.isOpen { paper.gone = c; paper.close() }
        if scene == .menu { layCards() } else { showMenu() }
        notice = ("it lives here now", now + 4)
    }

    /// Everything that's on the main menu already.
    private func taken(withHat: Bool = true, withCog: Bool = true) -> [CGRect] {
        var all = menu.others(nil).map { CGRect(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height + 62) }
        func around(_ p: CGPoint, _ s: CGSize) -> CGRect { CGRect(x: p.x - s.width / 2, y: p.y - s.height / 2, width: s.width, height: s.height) }
        if box.isThere { all.append(around(deckPlace, Deck.size)) }
        all.append(around(bookPlace, Book.size))
        if withHat, !tricks.all.isEmpty { all.append(around(hat.isOpen ? hat.place : hatPlace, TopHat.size)) }
        if withCog { all.append(around(cog.isOpen ? cog.place : cogPlace, Cog.size)) }
        // The frog, its label, and the button that puts everything back.
        all.append(CGRect(x: nest.x - 170, y: nest.y - 84, width: 340, height: 118))
        all.append(CGRect(x: size.width - 140, y: size.height - 60, width: 140, height: 60))
        return all
    }

    /// Puts the cards you kept in their places. The new one comes flying.
    func layCards(afresh: Bool = false, after wait: Double = 0) {
        let shelf = froggy.shelf, isNew = !shelf.isOpen, near = box.isThere ? deckPlace : CGPoint(x: size.width / 2, y: perch.y - 200)
        // With a lot of cards, the photos make themselves smaller.
        let wasSmall = menu.isSmall, wereSmall = !afresh && Kept.store.bool(forKey: "small photos")
        var afresh = afresh
        menu.isSmall = false
        // What's taken changes with the size of the photos, so it looks again once they're small.
        var taken = taken()
        if wereSmall, shelf.covers(menu.others(nil)) {
            // They'd only end up below a card.
            menu.isSmall = true
            taken = self.taken()
        } else if !shelf.fits(around: taken, near: near, afresh: afresh) {
            menu.isSmall = true
            taken = self.taken()
            // Cards you never moved may move a little, if that's what it takes.
            if !afresh, !shelf.fits(around: taken, near: near), shelf.fits(around: taken, near: near, afresh: true) { afresh = true }
        }
        if menu.isSmall != wasSmall { menu.settle() }
        if menu.isSmall != Kept.store.bool(forKey: "small photos") { Kept.store.set(menu.isSmall, forKey: "small photos") }
        shelf.arrange(around: taken, near: near, afresh: afresh)
        if let new = coming ?? shelf.cards.last.flatMap({ shelf.frame($0).isEmpty ? ($0, frog.mouth()) : nil }), !isNew { shelf.open(after: 0, new: new.card, from: new.from, onlyNew: true) } else if isNew { shelf.open(after: wait, new: coming?.card, from: coming?.from) }
        coming = nil
    }

    /// The hat comes with the first trick, and goes with the last.
    func showHat() {
        guard scene == .menu else { return }
        if tricks.all.isEmpty { hat.close() } else if !hat.isOpen { hat.open(at: hatPlace); hat.glitter(); layCards() } else { hat.glitter() }
    }

    func teach(_ name: String) {
        guard froggy.notebook.hasYes else { return showTerms() }
        guard let watch else { return }
        if scene == .talk { handOver() } else { typed = "" }
        watch(name)
    }
    func crossOut(_ id: Int) {}

    func openCard(_ c: Card) { notice = nil; let f = froggy.shelf.frame(c); show(kept: c, from: CGPoint(x: f.midX, y: f.midY)) }

    /// Something in your calendar starts in a few minutes.
    func soon(_ e: Agenda.Event, _ minutes: Int) {
        sounds.croak(); sounds.news()
        frog.play(.croak); if !frog.isAloft { frog.hop(height: 34) }
        if let c = froggy.shelf.cards.first(where: \.hasAgenda) { froggy.shelf.knock(c.number, 200) }
        let words = "\(e.title.lowercased()) in \(minutes == 1 ? "a minute" : "\(minutes) minutes")"
        mention(words, for: 14); say(words)
    }

    /// It fell asleep, or it woke up.
    func focusChanged(_ p: Focus.Phase) {
        guard p == .done || p == .ready else { return }
        sounds.wakeUp(); sounds.ring()
        frog.play(.wake); if !frog.isAloft { frog.hop(height: 40) }
        say(focus.line ?? "")
    }

    /// A timer is done.
    func ring(_ c: Card) {
        sounds.ring()
        frog.play(.wake); if !frog.isAloft { frog.hop(height: 44) }
        froggy.shelf.knock(c.number, 260)
        notice = ("time's up! " + c.title, now + 12)
        say("Time's up. " + c.title)
    }
    func lookAtScreen() async -> Wire.Answer { .no("They're looking at Phota's own window, so there's nothing to see. If they call you with the shortcut key from another app, you can look at that one.") }
    func typeHere(_ text: String) async -> Wire.Answer { .no("They're in Phota's own window. If they call you with the shortcut key from another app, you can type there. Just give them the text.") }

    /// For its hands it has to be where you are: on top of the other app. So the frog over there goes on with this talk.
    func useHands(_ input: JSON) async -> Wire.Answer {
        guard let lend else { return .no("You can't use your hands right now.") }
        return await lend(input)
    }
    func putDown() {}

    /// The talk goes on somewhere else.
    func handOver() {
        talk.card = nil; talk.about = nil; talk.moveOn(); talk.trick = nil; talk.fed = []; typed = ""; talk.doing = nil
        paper.close()
        showMenu()
    }

    // MARK: Time

    /// What it wears, where the notebook lies, and what's on the paper. True if something changed.
    func froggyStep(_ dt: Double) -> Bool {
        var job: Frog.Job?
        if scene == .talk && froggy.isBusy || now < talk.bow {
            job = workJob()
        } else if scene == .menu, grip == nil, !box.isPlaying, seat == .label {
            let isOver = pointer.map(frog.contains) ?? false
            if memories.isUp { job = nil } else if focus.isNapping, since > 0.6 { job = isOver ? nil : .sleeping } else if dinner.part != nil { job = .searching } else if case .fetching = updater.state { job = .building } else if updater.news != nil, since > 1 { job = .carrying } else if jobs.working != nil, since > 0.6 { job = isOver ? nil : Self.wear(jobs.doing.what) } else if froggy.learner.isLearning, since > 2 { job = isOver ? nil : .reading } else if since > 75, !isOver, !(5..<23).contains(Calendar.current.component(.hour, from: .now)) { job = .sleeping }
        }
        if scene == .setup { job = setupJob() }
        if scene == .wall, now < studio.until { job = .shooting }
        dress(for: job)
        unwrap()
        frog.isTalking = scene == .talk && paper.isOpen && paper.kind == .talk && !paper.isTold
        book.isNew = !froggy.notebook.hasYes
        book.isWriting = froggy.learner.isLearning
        let isHolding = grip?.thing == .book && grip?.isMoving == true
        let isHatMoving = hat.step(dt, pointer: grip == nil || grip?.thing == .hat && grip?.isMoving == true ? pointer : nil)
        let isBookMoving = book.step(dt, pointer: grip == nil || isHolding ? pointer : nil) || isHatMoving
        let isCogMoving = cog.step(dt, pointer: grip == nil || grip?.thing == .cog && grip?.isMoving == true ? pointer : nil)
        let isPin = if case .pin = grip?.thing { true } else { false }, isFree = pointer.map { !frog.contains($0) && !label.frame.contains($0) } ?? false
        let isShelfBusy = froggy.shelf.step(dt, pointer: scene == .menu && (grip == nil && isFree || isPin) ? pointer : nil)
        return paper.step(dt, pointer: scene == .talk || scene == .setup ? pointer : nil) || isBookMoving || isCogMoving || isShelfBusy || frog.job != nil || frog.isTalking
    }

    /// What the label says about the notebook, or about what the frog could do for you.
    var froggyTip: String? {
        if let (c, hit) = froggy.shelf.over {
            if froggy.shelf.wrapped.contains(c.number) { return "for you" }
            switch hit {
            case .check, .less, .more, .button, .row, .calendar: return nil
            case .game: return c.isPlaying ? nil : "play " + c.title
            case .event: return "join it"
            case .fold: return c.isFolded ? "unfold it" : "fold it"
            case .photo: return c.photos.isEmpty ? "looking for photos" : "see all \(c.photos.count)"
            case .body: if let j = jobs.job(for: c) { return "new " + j.when(now: Jobs.now) }; if c.isFolded { return "unfold it" }; if c.isAlive { return "live" }; return c.spec.source != nil ? c.fetched.map { "from " + Fill.ago($0) } ?? "looking" : "click to change it"
            }
        }
        if cog.isHovered { return "settings" }
        if hat.isHovered { return tricks.all.count == 1 ? tricks.all[0].name : "my \(tricks.all.count) tricks" }
        if book.isHovered { return !froggy.notebook.hasYes ? "let me get to know you" : froggy.notebook.isPaused ? "my notebook" : { if case .learning(let what) = froggy.learner.state { "learning: " + what } else { "what i know about you" } }() }
        return nil
    }
}
