import AppKit
import Metal

/// The frog on top of whatever app you're in. It's the same frog as in Phota's own window, with the same head, but here
/// it has no room of its own: it hops up from below your screen, helps, and dives away again.
final class Visitor: Host {
    /// Away, waiting for your words, talking, working while you do something else, writing down what you say, using your
    /// mouse and keyboard, watching you do something, asleep in the corner while you focus, or leaving.
    enum Mood { case away, here, talk, aside, hear, work, watch, nap, leave }
    /// Who your words are for.
    private enum Ear { case app, frog, stage }

    let stage: Stage, frog: Frog, label = Label(), paper: Paper, talk = Talk(), renderer: Renderer
    var sounds: Sounds { stage.sounds }
    var box: Jukebox { stage.box }
    var froggy: Froggy { stage.froggy }
    let ears = Ears()

    private(set) var mood = Mood.away
    private(set) var since = 0.0, now = 0.0
    private(set) var size = CGSize(width: 1280, height: 800), scale = 2.0
    /// The top of the Dock, or the bottom of the screen. And the bottom of the menu bar.
    private var floor = 800.0, roof = 30.0
    /// Its hands, and how they look.
    let reach = Reach(), work = HandWork()
    /// What you're showing it.
    let along = WatchAlong()
    /// From a place on the Mac to a place in this window, and back.
    var here: (CGRect) -> CGRect = { $0 }, there: (CGRect) -> CGRect = { $0 }
    private(set) var pointer: CGPoint?
    private(set) var isLively = true
    var calm: Bool { stage.calm }
    var say: (String) -> Void = { _ in }

    // The window does this.
    var onShow: (_ takesKeys: Bool) -> Void = { _ in }, onHide: () -> Void = {}, onKeys: (Bool) -> Void = { _ in }
    /// Opens Phota's own window.
    var openPhota: () -> Void = {}
    /// Phota's own window is the one you're typing in.
    var isPhotaInFront: () -> Bool = { false }
    /// Nobody is looking at the stage, so its clock stands still.
    var isStageAsleep: () -> Bool = { true }
    var screen: () -> CGDirectDisplayID = { CGMainDisplayID() }
    /// The key you call it with.
    var keyName = OneKey.Choice.command.name

    var typed = ""
    var notice: (text: String, until: Double)?, leavesAt = Double.infinity
    private var hint = "", looking: Task<Void, Never>?, looksFor: Frog.Job?
    /// The app you were in when you called.
    private var app: Look.App?
    /// It has an answer that you haven't seen. And when you left it with the paper still open.
    private var isReady = false, leftAt: Double?, hasWorked = false
    private var album: (found: [Int], words: String)?
    private var ear: Ear?, bars = [Int](repeating: 1, count: 6), barAt = 0.0, volume: Double?, isPuzzled = false
    /// When you pressed the key, and whether it had to come up for it.
    private var heldAt = 0.0, wasAway = false
    /// The last thing you dictated, in case it ended up in the wrong place.
    private(set) var lastSaid = ""
    private struct Grip { var start: CGPoint, offset: CGSize, at: Double, isMoving = false, isTalk = false }
    private var grip: Grip?
    /// Something that waits until it has landed.
    var soon: (at: Double, what: () -> Void)?
    private var frogCanvas = FrogArt.canvas, isStale = true

    init(stage: Stage, frog svg: Data) {
        self.stage = stage
        renderer = Renderer(like: stage.renderer)
        renderer.isClear = true
        frog = Frog(art: FrogArt(svg: svg))
        paper = Paper(renderer: renderer)
        paper.hasEdge = true; label.hasEdge = true
        paper.tallest = 560
        paper.photo = { [unowned stage] in await stage.picture($0) }
        paper.onLetter = { [unowned self] in sounds.talk($0) }
        paper.photos = { [unowned stage] in stage.froggy.shelf.photos($0, $1) }
        stage.froggy.shelf.onRing = { [unowned self] in ring($0) }
        Agenda.shared.onSoon = { [unowned self] e, m in soon(e, m) }
        focus.onPhase = { [unowned self] in focusChanged($0) }
        focus.onPulse = { [unowned self] in napIfFree() }
        frog.onTurn = { [unowned self] in sounds.wakeUp() }
        frog.onGrown = { [unowned self] age in guard mood == .here || mood == .aside else { return }; sounds.tada(); frog.hop(height: 34); mention(Growth.words(age), for: 5) }
        stage.froggy.jobs.onNews = { [unowned self] in bring() }
        frog.onMove = { [unowned self] in if $0 == .hop { sounds.hop(frog.hopHeight) } else { sounds.frog($0) } }
        frog.onLand = { [unowned self] in if mood != .leave { label.knock(110); if frog.hopHeight > 20 { sounds.land() } } }
        frog.onHit = { [unowned self] in if mood == .talk { sounds.hammer() } }
    }

    // MARK: Places

    /// Where you put it, from the middle of the screen and from the floor, so it fits every screen.
    private var spot: CGSize {
        get { let s = Kept.store.array(forKey: "seat") as? [Double] ?? []; return s.count == 2 ? CGSize(width: s[0], height: s[1]) : .zero }
        set { Kept.store.set([newValue.width, newValue.height], forKey: "seat") }
    }
    private var home: CGPoint {
        let s = spot, low = floor - 12 - Double(Label.height) * Style.perch.text
        return CGPoint(x: clamp(size.width / 2 + s.width, 60, size.width - 60).rounded(), y: clamp(low - s.height, 110, low).rounded())
    }
    /// The paper needs room above its head. If there isn't enough, it sits a bit lower.
    private var seat: CGPoint {
        if mood == .nap { return corner }
        let h = home, low = floor - 12 - Double(Label.height) * Style.perch.text
        return mood == .talk ? CGPoint(x: h.x, y: min(low, max(h.y, paper.kind == .talk ? 520 : 700))) : h
    }
    /// Where it sleeps: out of your way, on the right. Or wherever you put it to bed.
    private var bed: CGSize {
        get { let s = Kept.store.array(forKey: "bed") as? [Double] ?? []; return s.count == 2 ? CGSize(width: s[0], height: s[1]) : CGSize(width: 104, height: 0) }
        set { Kept.store.set([newValue.width, newValue.height], forKey: "bed") }
    }
    private var corner: CGPoint {
        let low = floor - 12 - Double(Label.height) * Style.perch.text
        return CGPoint(x: clamp(size.width - bed.width, 60, size.width - 60).rounded(), y: clamp(low - bed.height, 110, low).rounded())
    }
    var paperSpot: CGPoint { CGPoint(x: seat.x, y: seat.y - 104) }

    func resize(_ size: CGSize, scale: Double, floor: Double, roof: Double = 30) {
        guard size != self.size || scale != self.scale || floor != self.floor || roof != self.roof || !label.isPlaced else { return }
        self.size = size; self.scale = scale; self.floor = floor; self.roof = roof
        isStale = true
        label.room = size.width
        paper.resize(size, anchor: paperSpot)
        frog.place(at: seat, size: Style.perch.frog)
        label.place(mood == .away ? CGPoint(x: seat.x, y: size.height + 40) : seat, size: Style.perch.text, animated: false)
    }

    func settle() {
        paper.move(to: paperSpot)
        label.place(seat, size: Style.perch.text, animated: !calm)
        if abs(frog.ground.x - seat.x) > 3 || abs(frog.ground.y - seat.y) > 3 { frog.hop(to: seat, size: Style.perch.frog, height: 50) }
    }

    func go(_ next: Mood) { Console.now?.stop(); mood = next; since = 0; leavesAt = .infinity; soon = nil; isStale = true }

    // MARK: Coming and going

    /// You tapped the key.
    func tap() {
        guard ear == nil else { return }
        switch mood {
        case .away, .leave: come()
        case .nap: wakeFrom()
        case .here, .talk: if froggy.isBusy, froggy.host === self { stepAside() } else { leaveTalk() }
        case .aside: comeBack()
        case .work: frog.play(.croak); sounds.croak()
        case .watch: stopWatching()
        case .hear: break
        }
    }

    private func come() {
        app = Look.app
        stage.sounds.warmUp()
        onShow(true)
        frog.calm = calm; paper.calm = calm
        arrive(.here)
        welcome()
    }

    private func welcome() {
        let hasMore = isReady || leftAt.map({ now - $0 < 120 }) ?? false
        leftAt = nil
        if hasMet, !isReady, newsLine != nil { soon = (now + (calm ? 0 : 0.5), { [unowned self] in if mood == .here, typed.isEmpty { showNews() } }); return }
        // First it lands, and then it unfolds its paper.
        if hasMore || !hasMet { soon = (now + (calm ? 0 : 0.5), { [unowned self] in guard mood == .here else { return }; if hasMore { comeBack() } else { go(.talk); meet() } }); return }
        say("Froggy. Ask me anything")
    }

    /// Up from below the edge of the screen.
    func arrive(_ next: Mood) {
        go(next)
        typed = ""; notice = nil; frog.job = nil
        let s = seat
        if calm { frog.place(at: s, size: Style.perch.frog); return label.place(s, size: Style.perch.text, animated: false) }
        frog.place(at: CGPoint(x: s.x - 70, y: size.height + 70), size: Style.perch.frog)
        label.place(CGPoint(x: s.x, y: size.height + 40), size: Style.perch.text, animated: false)
        label.place(s, size: Style.perch.text, animated: true)
        frog.hop(to: s, height: 130)
    }

    // MARK: At work

    /// Out of Phota's own window, on its way to another app.
    func comeOut() {
        guard mood == .away || mood == .leave else { return }
        app = nil; isReady = false; leftAt = nil; album = nil
        onShow(true); frog.calm = calm; paper.calm = calm
        arrive(.aside)
    }

    /// It has the mouse now. Its label goes up to the edge of the screen, with a stop button on it.
    func goToWork(_ words: String) {
        if mood == .away || mood == .leave { stage.sounds.warmUp(); onShow(false); frog.calm = calm; paper.calm = calm; arrive(.work) }
        if paper.isOpen { paper.close(); sounds.paper(false) }
        let isNew = !reach.isOn
        go(.work)
        reach.calm = calm
        reach.rise(words)
        onKeys(false)
        hang()
        if isNew { sounds.pond(true); if !frog.isPlaying(.hop) { frog.hop(height: 26) } }
    }

    /// The sign hangs in the middle, unless the frog has something to do right there.
    func hang() {
        let half = max(120, label.frame.width / 2 + 14), high = Double(Label.height) * Style.perch.text
        var p = CGPoint(x: (size.width / 2).rounded(), y: roof + 14)
        if let t = reach.target?.insetBy(dx: -46, dy: -46), t.minY < p.y + high + 6, t.maxY > p.y - 6, t.minX < p.x + half, t.maxX > p.x - half {
            // To the nearest side with room for it. Next to something as wide as the screen, below it.
            let places = [t.minX - half, t.maxX + half].filter { $0 > half && $0 < size.width - half }.sorted { abs($0 - p.x) < abs($1 - p.x) }
            if let x = places.first { p.x = x.rounded() } else { p.y = t.maxY + 24 }
        }
        if abs(label.goal.x - p.x) > 2 || abs(label.goal.y - p.y) > 2 { label.place(p, size: Style.perch.text, animated: !calm, quickly: since > 0.6) }
    }

    /// Its hands are free again. It goes back to its place, and thinks about what to say.
    func stopWork() {
        guard reach.isOn else { return }
        reach.sink()
        sounds.pond(false)
        hasWorked = true
        if mood == .work { go(.aside); settle() }
    }

    /// Back to what it was telling you. By itself it never takes your keyboard.
    private func comeBack(takingKeys: Bool = true) {
        // It came to tell you something it did by itself.
        if !isReady, !(froggy.isBusy && froggy.host === self), newsLine != nil { app = Look.app; onKeys(true); return showNews() }
        isReady = false; leftAt = nil
        if takingKeys { onKeys(true) }
        go(.talk)
        paper.resize(size, anchor: paperSpot)
        paper.reopen()
        if froggy.isBusy, froggy.requests.isEmpty { paper.busy = "" }
        if let album { showMore(album.found.count) }
        offer()
        sounds.paper(true)
        settle()
    }

    /// You're going on with something else. It keeps working, with its paper folded up.
    private func stepAside() {
        hasWorked = false
        uncover()
        go(.aside)
        paper.close()
        sounds.paper(false)
        onKeys(false)
        settle()
    }

    func leaveTalk() {
        if froggy.isBusy, froggy.host === self { froggy.interrupt() }
        putDown(); work.forget(); hasWorked = false; dropEyes()
        talk.isBurning = false; talk.waiting = nil; talk.fed = []; talk.card = nil; talk.about = nil; talk.moveOn()
        isReady = false; leftAt = nil
        leave()
    }

    // MARK: Cards

    /// It's on your home screen, and that's somewhere else. So you can go and look, or go on with what you were doing.
    func hasKept(_ c: Card) {
        if mood == .talk, paper.isOpen { paper.foot = .init(title: "it's on your home screen now.", buttons: [.init(id: "home", title: "show me")]) } else { mention("it's on your home screen", for: 3); leavesAt = now + 4 }
        typed = ""
        frog.hop(height: 20)
    }

    /// The page with its tricks, or the notebook, closes when you click somewhere else.
    private var isLeaflet: Bool { [.book, .tricks, .settings].contains(paper.kind) }

    func openPhotos(_ found: [Int], called words: String) { album = (found, words); seeAll() }

    /// A timer is done. Wherever you are, it comes to tell you.
    func ring(_ c: Card) {
        guard isStageAsleep() || mood == .work, ear == nil else { return stage.ring(c) }
        // It's in the middle of something, and it can say it from there.
        if mood == .work { sounds.ring(); reach.tell("time's up! " + c.title); return say("Time's up. " + c.title) }
        stage.sounds.warmUp()
        if mood == .away || mood == .leave { onShow(false); frog.calm = calm; paper.calm = calm; arrive(.here); leavesAt = now + 14 }
        sounds.ring()
        frog.play(.wake)
        mention("time's up! " + c.title, for: 13)
        say("Time's up. " + c.title)
    }

    /// It made something while you were busy with something else, or away. It comes up, and waits a moment.
    func bring() -> Bool {
        guard isStageAsleep() else { return stage.bring() }
        guard ear == nil, !focus.isOn, mood == .away, !froggy.isBusy, let line = newsLine else { return false }
        stage.sounds.warmUp()
        onShow(false); frog.calm = calm; paper.calm = calm
        arrive(.aside); isReady = false
        leavesAt = now + 45
        sounds.news()
        frog.play(.wake)
        say(line)
        return true
    }

    // MARK: Sleeping next to you

    /// While you focus it sleeps in the corner of your screen. In Phota's own window it sleeps there.
    private func napIfFree() {
        if mood == .nap, !isStageAsleep() || !focus.isOn { return focus.isOn ? leaveBed() : () }
        guard mood == .away, focus.phase == .work || focus.phase == .rest, isStageAsleep(), ear == nil else { return }
        onShow(false); frog.calm = calm; paper.calm = calm
        arrive(.nap)
    }
    private func leaveBed() { go(.here); leave() }

    /// You called it, so it's up for a moment.
    private func wakeFrom() {
        app = Look.app
        onShow(true)
        frog.play(.wake)
        go(.here); settle()
        say("Froggy. Ask me anything")
    }

    func focusChanged(_ p: Focus.Phase) {
        guard isStageAsleep(), ear == nil else { stage.focusChanged(p); return }
        switch p {
        case .off: if mood == .nap { go(.here); settle(); leavesAt = now + 3 }
        // First it says good night, and then it goes to its corner.
        case .work, .rest: if mood == .here { onKeys(false); leavesAt = now + 3.4 } else { napIfFree() }
        case .done, .ready:
            stage.sounds.warmUp()
            if mood == .away || mood == .leave { onShow(false); frog.calm = calm; paper.calm = calm; arrive(.nap) } else if mood != .nap { sounds.ring(); return }
            sounds.wakeUp(); sounds.ring()
            frog.play(.wake); if !frog.isAloft { frog.hop(height: 40) }
            say(focus.line ?? "")
            // Nobody there? Then it's over.
            since = 0
        }
    }

    /// Something in your calendar starts in a few minutes. A click, and you're in the call.
    private var joins: String?
    func soon(_ e: Agenda.Event, _ minutes: Int) {
        guard isStageAsleep(), ear == nil, mood != .work, mood != .watch else { return stage.soon(e, minutes) }
        stage.sounds.warmUp()
        if [.away, .leave, .nap].contains(mood) { if mood == .nap { go(.here); settle() } else { onShow(false); frog.calm = calm; paper.calm = calm; arrive(.here) }; leavesAt = now + 40 }
        joins = e.link.isEmpty ? nil : e.link
        sounds.croak(); sounds.news(); frog.play(.croak)
        let words = "\(e.title.lowercased().prefix(30)) in \(minutes == 1 ? "a minute" : "\(minutes) minutes")"
        mention(words + (joins == nil ? "" : ". click to join"), for: 38); say(words)
    }

    // MARK: Things that need Phota's own window

    private func inPhota(_ what: @escaping (Stage) -> Void) { leave(); openPhota(); stage.whenReady { [unowned stage] in what(stage) } }
    func tidyPhotos() { inPhota { $0.tidyPhotos() } }
    func showMemory() { inPhota { $0.showMemory() } }
    func openBooth() { inPhota { $0.openBooth() } }
    func best(_ i: Int) async -> CGImage? { await stage.picture(i) }
    /// The window knows how to do this.
    var onShare: (URL, CGRect) -> Void = { _, _ in }
    func share(_ file: URL, _ from: CGRect) { onShare(file, from) }

    func goodbye(_ words: String) {
        paper.close(); sounds.paper(false)
        onKeys(false)
        go(.here); settle()
        mention(words, for: 3); leavesAt = now + 2
    }

    private func leave() {
        guard mood != .leave, mood != .away, mood != .nap else { return }
        // It goes back to bed.
        if focus.isOn, focus.phase != .done, focus.phase != .ready, isStageAsleep(), !isPhotaInFront() {
            isGuiding = false
            if paper.isOpen { paper.close(); sounds.paper(false) }
            stopLooking(); typed = ""; grip = nil; notice = nil
            onKeys(false); go(.nap); return settle()
        }
        isGuiding = false
        if paper.isOpen { paper.close(); sounds.paper(false) }
        stopLooking()
        typed = ""; grip = nil
        go(.leave)
        frog.job = nil; frog.stop(.listen); frog.alert.goal = 0
        onKeys(false)
        if calm { return hide() }
        frog.hop(to: CGPoint(x: frog.ground.x + 80, y: size.height + 90), height: 70)
        // It needs something to jump from, so the label goes a moment later.
        soon = (now + 0.13, { [unowned self] in label.place(CGPoint(x: seat.x, y: size.height + 40), size: Style.perch.text, animated: true) })
    }

    private func hide() {
        go(.away)
        frog.groove.jump(to: 0); frog.phones.jump(to: 0)
        onHide()
    }

    /// You clicked somewhere else.
    func lostKeys() {
        guard ear != .frog else { return }
        uncover()
        switch mood {
        case .here: leave()
        case .talk where paper.kind != .talk: if isLeaflet { leaveTalk() }
        // It's waiting for your yes, so it doesn't hide.
        case .talk where !froggy.requests.isEmpty && froggy.host === self: break
        case .talk where froggy.isBusy && froggy.host === self: stepAside()
        case .talk: leave(); leftAt = now
        default: break
        }
    }

    // MARK: Showing you the way

    /// You're in another app for something it needs, so it sits there and says what to do.
    private var isGuiding = false
    func guide(_ words: String) {
        guard ear == nil, mood == .away || mood == .leave else { return }
        stage.sounds.warmUp()
        onShow(false); frog.calm = calm; paper.calm = calm
        arrive(.here)
        isGuiding = true
        mention(words, for: 1200); leavesAt = now + 1200
        say(words)
    }
    /// That's done, so back to where you were.
    func thank() {
        guard isGuiding else { return openPhota() }
        frog.play(.wake); frog.hop(height: 34); sounds.found()
        mention("thank you!", for: 4)
        soon = (now + 1.2, { [unowned self] in backToPhota() })
    }
    func hush() { if isGuiding { isGuiding = false; leave() } }
    private func backToPhota() { isGuiding = false; leave(); openPhota() }

    // MARK: The first time

    private var hasMet: Bool { get { Kept.store.bool(forKey: "met") } set { Kept.store.set(newValue, forKey: "met") } }

    private func meet() {
        hasMet = true
        paper.resize(size, anchor: paperSpot)
        paper.open(.terms, from: paperSpot, [
            .title("hi! i can be everywhere now"),
            .text("tap **\(keyName)** in any app, and i'm there. tap it again and i'm gone."),
            .gap(2),
            .text("hold **\(keyName)** and talk, and i type what you say, right where your cursor is."),
            .gap(2),
            .text("you can pick me up and put me anywhere. shall i come along when your mac starts?"),
        ], foot: .init(buttons: [.init(id: "come-along", title: "yes, come along", isMain: true), .init(id: "just-now", title: "not now")]))
        sounds.paper(true)
        settle()
        say(paper.read)
    }

    func pressMore(_ button: String) {
        switch button {
        case "come-along", "just-now":
            sounds.answer(button == "come-along")
            if button == "come-along" { Login.isOn = true }
            paper.close(); go(.here); settle()
            onKeys(true)
        case "typing", "allow-watching": Typist.ask(); leave()
        case "start-watching": sounds.answer(true); watch()
        case "learn-it": learnSeen(typed)
        case "microphone": launchSettings("Privacy_Microphone"); leave()
        case "all-photos": seeAll()
        case "home": leave(); openPhota()
        default: break
        }
    }

    private func launchSettings(_ page: String) {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "home") != nil { return }
        #endif
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + page) { NSWorkspace.shared.open(url) }
    }

    // MARK: Talking

    var isTalking: Bool { mood == .talk }
    var isShowing: Bool { true }
    var canEat: Bool { ear == nil }
    var whereYouAre: String? { app?.name }

    func enterTalk() {
        guard mood != .talk else { return }
        let wasAside = mood == .aside || mood == .work
        // It had the keyboard for the app below. Now it needs your y or n, and that may never end up in there.
        if mood == .work { reach.rest(); onKeys(true) }
        go(.talk)
        paper.resize(size, anchor: paperSpot)
        // It was working quietly, and now it needs you. What it said so far is still on its paper.
        if wasAside, paper.kind == .talk { paper.reopen() }
        settle()
    }

    func stopLooking() { looking?.cancel(); looking = nil; looksFor = nil; frog.stop(.listen) }
    func mention(_ words: String, for seconds: Double) { notice = (words, now + seconds) }
    func pressSetup(row id: Int) {}
    func pressSetup(cap n: Int) {}
    func hasOpened() { if froggy.isBusy, froggy.host === self { if mood == .talk { stepAside() } } else { leave() } }

    var isDiscreet: Bool { mood == .aside }

    /// The answer came while you were doing something else. It doesn't get in your way: it hops, and waits.
    func endsQuietly(_ words: String) -> Bool {
        guard mood == .aside else { return false }
        // You took your mouse back.
        if work.wasStopped { work.wasStopped = false; hasWorked = false; mention("okay, it's all yours", for: 6); leavesAt = now + 3; return true }
        // You were watching it work, so you want to hear how it went.
        if hasWorked, !words.isEmpty { hasWorked = false; if talk.bow < now { frog.play(.wake); sounds.found() }; comeBack(takingKeys: false); say("Done. " + words); return true }
        isReady = true
        since = 0; leavesAt = now + 40
        frog.play(.wake); if talk.bow < now { frog.hop(height: 34); sounds.found() }
        say("Done. " + words)
        return true
    }

    /// You typed something, or said it, and pressed return.
    func send(_ words: String) {
        // The name of what you just showed it. You may have said it out loud, so then you can still change it.
        if isNaming { return typed.isEmpty ? write(Trick.tidy(words)) : learnSeen(words) }
        if trickHint(words) != nil { album = nil; return askFrog(words) }
        if let c = Command(words), c != .wakeUp || focus.isOn { album = nil; return askFrog(words) }
        let plain = words.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .,!?"))
        if box.isThere, plain != "wat is dit", let wish = Wish(plain) { return tune(wish) }
        if Stage.isForPhotos(plain) { return findPhotos(words) }
        album = nil
        askFrog(words)
    }

    func write(_ text: String) {
        if text.count < typed.count { sounds.erase() } else { sounds.type() }
        typed = text
        leavesAt = .infinity
        if isNaming { hint = "return: learn it"; return }
        let plain = text.lowercased()
        if let trick = trickHint(text) { hint = trick; froggy.wakeUp() } else if box.isThere, let wish = Wish(plain) { hint = wish.promise.isEmpty ? "return: play" : "return: " + wish.promise } else if Stage.isForPhotos(plain) { hint = "return: find" } else {
            hint = "return"
            if text.count > 2 { froggy.wakeUp() }
        }
    }

    func paste(_ text: String) { guard [.here, .talk].contains(mood), ear == nil else { return }; write(typed + text) }

    /// The words it said last, for ⌘C.
    func copyAnswer() -> String? {
        guard mood == .talk, paper.kind == .talk, !talk.reply.isEmpty else { return nil }
        mention("copied", for: 1.6); sounds.put()
        return talk.reply
    }

    /// True if the key meant something.
    func key(_ code: UInt16, _ text: String, again: Bool = false) -> Bool {
        if let g = Console.now { _ = g.down(code, text, again: again); return true }
        guard mood == .here || mood == .talk, ear == nil else { return false }
        let isLetter = text.unicodeScalars.first.map { $0.value >= 32 && $0.value != 127 && !(0xF700...0xF8FF).contains($0.value) } ?? false
        if mood == .here, [125, 126].contains(code) { return false }
        return talkKey(code, text, isLetter)
    }

    // MARK: Music

    private func tune(_ wish: Wish) {
        typed = ""
        sounds.button()
        func bye(_ words: String, _ seconds: Double = 2.2) { mention(words, for: seconds + 1); leavesAt = now + seconds }
        if mood == .talk { paper.close(); go(.here); settle() }
        switch wish {
        case .find(let name):
            guard !name.isEmpty else { return }
            stopLooking()
            mention("listening", for: 30)
            frog.play(.listen)
            looking = Task {
                let song = try? await SongSearch.look(name).first
                guard !Task.isCancelled else { return }
                frog.stop(.listen)
                guard let song else { frog.play(.no); return bye("never heard of it") }
                guard !song.ids.isEmpty else { box.search(song); return bye("press play in spotify", 4) }
                mention(song.title.lowercased(), for: 30)
                let isOn = await putOn(song)
                guard !Task.isCancelled else { return }
                if isOn { bye("\(song.title.lowercased()) by \(song.artist.lowercased())", 5) } else { frog.play(.no); bye(box.isDenied ? "macos said no" : "that one won't play") }
            }
        case .play: box.tell(.play); bye("play")
        case .pause: box.tell(.pause); bye("pause")
        case .next: box.tell(.next); bye("next song")
        case .back: box.tell(.back); bye("previous song")
        case .louder, .softer: box.tell(.volume(clamp(box.volume + (wish == .louder ? 15 : -15), 0, 100))); bye("volume \(Int(box.volume))")
        case .volume(let v): box.tell(.volume(v)); bye("volume \(Int(v))")
        case .shuffle: box.tell(.shuffle(!box.status.isShuffling)); bye(box.status.isShuffling ? "shuffle on" : "shuffle off")
        case .what: bye(box.song.map { "\($0.title.lowercased()) by \($0.artist.lowercased())" } ?? "it's quiet here", 4)
        }
    }

    func putOn(_ song: Song) async -> Bool {
        frog.tune = song.title.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 9973 }
        return await box.play(song)
    }

    // MARK: Photos

    /// Found right here, without asking anyone.
    private func findPhotos(_ words: String) {
        typed = ""
        stopLooking()
        enterTalk()
        paper.open(.talk, from: paperSpot)
        paper.begin(words)
        paper.busy = "going through your photos"
        talk.reply = ""; looksFor = .searching
        sounds.ask()
        looking = Task {
            let found = await photos(words)
            guard !Task.isCancelled else { return }
            looksFor = nil
            paper.busy = nil
            guard let found else { return paper.say("i don't know your photos yet. open phota once, and let me look for them.") }
            guard !found.isEmpty else { frog.play(.no); return paper.say("no photos of that.") }
            paper.say(found.count == 1 ? "one photo." : "\(found.count) photos.")
            showPhotos(found, called: words)
        }
    }

    func photos(_ words: String) async -> [Int]? { await stage.photos(words) }

    func showPhotos(_ found: [Int], called words: String) {
        album = (found, words)
        if !isDiscreet {
            enterTalk()
            if !paper.isOpen || paper.kind != .talk { paper.open(.talk, from: paperSpot); paper.begin(words) }
            frog.play(.spit); sounds.cards(min(8, found.count))
        }
        paper.show(found.prefix(8).map { Paper.Thing(path: stage.path($0), link: nil, photo: $0, name: stage.when($0), note: "") }, from: frog.mouth())
        if !isDiscreet { showMore(found.count) }
    }

    private func showMore(_ count: Int) { if count > 8, froggy.requests.isEmpty { paper.foot = .init(buttons: [.init(id: "all-photos", title: "see all \(count)", isMain: true)]) } }

    func openPhoto(_ i: Int) {
        guard let album else { return }
        leave()
        openPhota()
        stage.whenReady { [unowned stage] in stage.showAll(album.found, called: album.words); stage.whenReady(in: 1) { stage.open(i) } }
    }

    private func seeAll() {
        guard let album else { return }
        leave()
        openPhota()
        stage.whenReady { [unowned stage] in stage.showAll(album.found, called: album.words) }
    }

    // MARK: Your screen

    /// Words that point at something you both can see.
    private static let pointing = #/\b(screen|scherm|this|these|here|dit|deze|hier|see|seeing|zie|look at|looking at|kijk|selected|selection|selectie|highlighted|that (?:mail|email|message|page|window|text|error)|die (?:mail|pagina|tekst))\b/#

    func putDown() { stopHands() }

    func lookAtScreen() async -> Wire.Answer {
        guard let app else { return .no("There's nothing in front of them that you could look at.") }
        if talk.question.lowercased().firstMatch(of: Visitor.pointing) == nil, !(await froggy.ask4("may i look at your screen?", "one look at \(app.name)", "the picture goes to claude, so i can see it")) { return .no("The user said no. Don't ask again now.") }
        guard Look.mayLook else {
            Look.ask()
            return .no("macOS doesn't let Phota see the screen yet. Tell the user: switch on Phota in System Settings, Privacy & Security, Screen & System Audio Recording. Then open Phota again and ask once more. Until then they can paste the text to you.")
        }
        guard let picture = await Look.picture(of: screen()) else { return .no("The picture didn't work. Ask them to paste it to you.") }
        sounds.look()
        let more = Look.details(app)
        return .sees(picture, "image/jpeg", note: "They're in \(app.name)." + (more.window.isEmpty ? "" : " The window is called: \(more.window).") + (more.selected.isEmpty ? "" : " They selected this text:\n\(more.selected)"))
    }

    func typeHere(_ text: String) async -> Wire.Answer {
        let words = text.trimmingCharacters(in: .newlines)
        guard let app, !words.isEmpty else { return .no("There's no app to type in.") }
        guard Typist.mayType else {
            copy(words); Typist.ask()
            return .said("macOS doesn't let Phota type yet, so it's on the clipboard now. Tell them to press cmd v, and that they can switch on Phota under Accessibility in System Settings.")
        }
        guard await froggy.ask4("shall i type this in \(app.name.lowercased())?", "", words) else { return .no("The user said no.") }
        stepAside()
        // The app needs a moment to notice that it has the keyboard again.
        try? await Task.sleep(for: .milliseconds(350))
        // You went somewhere else in the meantime, or to a password box. Then it doesn't belong there.
        guard app.pid == 0 || NSWorkspace.shared.frontmostApplication?.processIdentifier == app.pid, !Typist.isSecret else {
            copy(words)
            return .said("They're somewhere else now, so you didn't type it. It's on the clipboard: tell them to press cmd v where they want it.")
        }
        await Typist.type(words)
        return .said("Typed. Say so in three words or less.")
    }

    private func copy(_ words: String) {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "home") != nil { return }
        #endif
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(words, forType: .string)
    }

    // MARK: Your voice

    /// You hold the key.
    func hold() {
        guard ear == nil, mood != .work else { return }
        if mood == .watch { return stopWatching() }
        if isPhotaInFront() {
            guard stage.canListen else { if stage.scene == .setup { stage.greet() }; return }
            ear = .stage
        } else {
            ear = mood == .here || mood == .talk && [.talk, .saw].contains(paper.kind) ? .frog : .app
            wasAway = mood == .away || mood == .leave
            if ear == .app {
                // Whatever it was doing, your words go first.
                if mood == .away || mood == .leave { onShow(false); frog.calm = calm; paper.calm = calm; arrive(.hear) } else { if paper.isOpen { paper.close() }; go(.hear); settle() }
            }
        }
        isPuzzled = false; leavesAt = .infinity; notice = nil; heldAt = now
        guard Ears.isAllowed == true else { return askForEars() }
        // The music goes down, or it would write down the lyrics.
        if box.isPlaying, box.isAllowed, box.volume > 12 { volume = box.volume; box.tell(.volume(max(6, box.volume * 0.15))) }
        sounds.listen(true)
        if ear != .stage { frog.phones.goal = 1; frog.play(.listen) }
        say("Listening")
        Task {
            do { try await ears.start() } catch {
                guard ear != nil else { return }
                let words: String = switch error as? Ears.Trouble { case .tooOld: "i can only listen on macos 26 or later"; case .denied: "macos said no"; case .noMicrophone: "i can't find a microphone"; case .noLanguage: "i don't speak your language yet"; case nil: "something went wrong" }
                let wasStage = ear == .stage
                endHearing()
                if wasStage { stage.mention(words, for: 4) } else { puzzled(words) }
            }
        }
    }

    /// The first time, macOS asks if it may hear you. After that, you hold the key again.
    private func askForEars() {
        let isNew = Ears.isAllowed == nil, wasStage = ear == .stage
        ear = nil
        if wasStage { stage.mention(isNew ? "macos wants your ok" : "macos said no", for: 5) } else if isNew { mention("macos wants your ok", for: 60) } else { return explain("let me hear you", "macos doesn't let me use the microphone. switch on **phota** there, and hold the key again.", "microphone") }
        guard isNew else { return }
        Task {
            let isFine = await Ears.ask()
            if wasStage { stage.mention(isFine ? "now hold it again" : "macos said no", for: 4) } else if isFine { mention("now hold it again", for: 6); if mood == .hear { go(.here); leavesAt = now + 5 } } else { puzzled("macos said no") }
        }
    }

    /// You let go, so that was it.
    func letGo() {
        guard let ear else { return }
        // Nobody can say something that quickly: it was a slow tap.
        if now - heldAt < 0.3, ears.guess.isEmpty { return ear == .stage ? neverMind() : slowTap() }
        guard ears.isOn else { return neverMind() }
        Task {
            let words = await ears.stop()
            guard self.ear == ear else { return }
            endHearing()
            if ear == .stage { stage.heard = nil }
            guard !words.isEmpty else { if ear == .stage { stage.mention("i didn't hear anything", for: 2) } else { puzzled("i didn't hear anything") }; return }
            say(words)
            switch ear {
            case .stage: stage.hear(words)
            case .frog: mood == .talk && !typed.isEmpty || mood == .here && !typed.isEmpty ? write(typed.trimmingCharacters(in: .whitespaces) + " " + words) : send(words)
            case .app: await put(words)
            }
        }
    }

    private func slowTap() {
        let isNew = ear == .app && wasAway
        ears.cancel(); endHearing()
        guard isNew else { return mood == .hear ? comeBack() : tap() }
        // It's there already, so it only takes off its headphones.
        app = Look.app
        go(.here); onShow(true)
        welcome()
    }

    func neverMind() {
        guard ear != nil else { return }
        let wasApp = ear == .app
        ears.cancel(); endHearing()
        if wasApp { goOn() }
    }

    private func endHearing() {
        ear = nil
        stage.heard = nil
        frog.stop(.listen); frog.voice = 0
        if let v = volume { volume = nil; box.tell(.volume(v)) }
        sounds.listen(false)
    }

    private func puzzled(_ words: String) {
        frog.play(.no)
        mention(words, for: 3); say(words)
        if mood == .hear { go(.here); leavesAt = now + (words.count > 24 ? 3 : 1.6) }
    }

    /// Dictation is over. Back to work, or away.
    private func goOn() {
        if froggy.isBusy && froggy.host === self || isReady { go(.aside); settle() } else { leave() }
    }

    /// The words go where your cursor is.
    private func put(_ words: String) async {
        lastSaid = words
        if Typist.isSecret { return puzzled("not in a password box") }
        guard Typist.mayType else {
            copy(words)
            if Kept.store.bool(forKey: "explained") { mention("copied. press ⌘v", for: 4); frog.play(.spit); go(.here); leavesAt = now + 3; return }
            Kept.store.set(true, forKey: "explained")
            return explain("shall i type it for you?", "then macos wants your ok, once. switch on **phota** under accessibility.\n\nuntil then i copy what you say. it's ready now: press **⌘v**.", "typing")
        }
        frog.play(.spit); sounds.typed()
        await Typist.type(words)
        // Long enough to see that it's done, and not longer.
        try? await Task.sleep(for: .milliseconds(420))
        if ear == nil, mood == .hear { goOn() }
    }

    func explain(_ title: String, _ words: String, _ button: String) {
        go(.talk)
        paper.open(.terms, from: paperSpot, [.title(title), .text(words)], foot: .init(buttons: [.init(id: button, title: "open settings", isMain: true), .init(id: "leave", title: "not now")]))
        paper.resize(size, anchor: paperSpot)
        settle()
        sounds.may(); say(title + ". " + words)
    }

    // MARK: The mouse

    func move(to p: CGPoint?) { pointer = p }

    /// Whether there's something of the frog at this point. Everywhere else, clicks go to the app below.
    func covers(_ p: CGPoint) -> Bool {
        // While it works, clicks are never for the frog. Its stop button has a window of its own.
        guard mood != .away, mood != .leave, mood != .work else { return false }
        return grip != nil || frog.contains(p) || label.frame.insetBy(dx: -4, dy: -4).contains(p) || paper.isOpen && paper.frame.contains(p)
    }

    var isOverSomething: Bool {
        guard let pointer else { return false }
        if grip != nil || frog.contains(pointer) || label.frame.contains(pointer) { return true }
        switch paper.hit(pointer) { case .button, .thing, .row, .cap: return true; case .note: return paper.isOnCross(pointer); case .card(let n, let hit): return paper.card(n).isLive(hit); default: return false }
    }

    /// True if you have the frog now, or the label it sits on.
    func press(at p: CGPoint) -> Bool {
        pointer = p
        guard mood != .work, frog.contains(p) || label.frame.contains(p) else { return false }
        grip = Grip(start: p, offset: CGSize(width: label.goal.x - p.x, height: label.goal.y - p.y), at: now)
        return true
    }

    func drag(to p: CGPoint) {
        guard var g = grip, !g.isTalk else { return }
        let last = pointer ?? p
        pointer = p
        if !g.isMoving {
            guard hypot(p.x - g.start.x, p.y - g.start.y) > 4 else { return }
            g.isMoving = true; grip = g
            frog.stop(.hop); frog.alert.goal = 1; sounds.pick()
        }
        frog.sway.speed -= (p.x - last.x) * 9
        let to = CGPoint(x: clamp(p.x + g.offset.width, 40, size.width - 40), y: clamp(p.y + g.offset.height, 90, floor - 34))
        label.place(to, size: Style.perch.text, animated: true, quickly: true)
        frog.float(at: CGPoint(x: to.x, y: to.y - 14), size: Style.perch.frog)
        if paper.isOpen { paper.move(to: CGPoint(x: to.x, y: to.y - 104)) }
    }

    func release(at p: CGPoint) {
        guard let g = grip else { return }
        grip = nil; pointer = p
        if g.isTalk { return letGo() }
        guard g.isMoving else {
            // Just a click.
            if let link = joins, notice.map({ now < $0.until }) ?? false { joins = nil; leavesAt = now + 1; Task { await follow(link) }; return }
            if mood == .nap { return pokeNap() }
            if mood == .watch { return stopWatching() }
            if mood == .aside { return comeBack() }
            if isGuiding { return backToPhota() }
            if frog.contains(p) { frog.play(.croak); sounds.croak() }
            return
        }
        let low = floor - 12 - Double(Label.height) * Style.perch.text
        if mood == .nap { bed = CGSize(width: size.width - label.goal.x, height: max(0, low - label.goal.y)) } else { spot = CGSize(width: label.goal.x - size.width / 2, height: max(0, low - label.goal.y)) }
        frog.alert.goal = 0
        label.place(seat, size: Style.perch.text, animated: !calm)
        paper.move(to: paperSpot)
        frog.hop(to: seat, size: Style.perch.frog, height: 16)
        sounds.put()
    }

    /// A click on it while it sleeps, or when it's time for something else.
    private func pokeNap() {
        if focus.phase == .work || focus.phase == .rest { onShow(true) }
        pokeFocus()
    }

    func click(at p: CGPoint) {
        pointer = p
        quitGame(at: p, onDesk: false)
        switch paper.hit(p) {
        case .button(let id): press(button: id)
        case .thing(let n): openThing(n)
        case .card(let n, let hit): press(paper.card(n), hit)
        case .note(let id): erase(note: id, at: p)
        case .row(let id): press(row: id, at: p)
        case .cap(let n): press(cap: n)
        case .paper, nil: break
        }
    }

    func scroll(_ dy: Double) { if paper.isOpen { paper.scroll(by: dy) } }

    // MARK: Time

    func redraw() { isStale = true }

    /// True if the screen has to be drawn again.
    func step(_ dt: Double) -> Bool {
        now += dt; since += dt
        if isStageAsleep() { stage.idle(dt) }
        if mood == .away { return false }
        if mood == .leave, since > 0.7 { hide(); return true }
        if let s = soon, now >= s.at { soon = nil; s.what() }
        // Well done, but nobody's there to hear it.
        if mood == .nap, focus.phase == .done || focus.phase == .ready, since > 90 { focus.stop(); go(.here); leave() }
        if now > leavesAt { leavesAt = .infinity; if mood == .aside || mood == .here, typed.isEmpty, ear == nil { leave() } }
        // Hold the frog itself, and it listens too.
        if let g = grip, !g.isMoving, !g.isTalk, now - g.at > 0.35, ear == nil, mood != .watch, frog.contains(g.start) { grip?.isTalk = true; hold() }

        listenAlong()
        reach.step(dt, frog)
        if mood == .work { workAlong() }
        if mood == .watch { watchOn() }
        let isOver = pointer.map { frog.contains($0) } ?? false
        frog.alert.goal = grip?.isMoving == true || isOver && mood != .leave ? 1 : 0
        frog.look(at: mood == .work ? reach.target.map { CGPoint(x: $0.midX, y: $0.midY) } ?? pointer : pointer)
        dress(for: ear != nil ? nil : mood == .work ? (reach.isIdle ? (talk.trick != nil ? .conjuring : .thinking) : reach.job) : mood == .watch ? (along.isPrivate ? .hiding : .watching) : [.talk, .aside].contains(mood) ? workJob() ?? looksFor : mood == .nap && focus.isNapping && !isOver && !frog.isPlaying(.hop) ? .sleeping : nil)
        frog.isTalking = mood == .talk && paper.isOpen && paper.kind == .talk && !paper.isTold
        let isPlaying = box.isPlaying && ear == nil && mood != .leave
        frog.phones.goal = ear != nil && ear != .stage || isPlaying || frog.isPlaying(.listen) ? 1 : 0
        frog.groove.goal = isPlaying && !calm && (mood == .here || mood == .aside || mood == .nap && focus.phase == .rest) && frog.job == nil && !frog.isPlaying(.listen) ? 1 : 0
        if isPlaying { frog.beat += dt * 1.9 }

        let wasMoving = label.isMoving
        frog.step(dt * reach.pace(frog))
        if grip?.isMoving != true, mood != .leave, mood != .work { frog.follow(label.top.y) }
        label.text = caption()
        if mood == .watch { label.isHot = pointer.map(label.frame.contains) ?? false } else if mood != .work { label.isHot = false }
        let words = label.canvas.pixels
        label.step(dt)
        let hasPaper = paper.step(dt, pointer: grip == nil ? pointer : nil)
        let before = frogCanvas.pixels
        frog.art.draw(frog.pose(), into: &frogCanvas)
        frogCanvas.addEdge(Style.ink)
        let wave = reach.beat
        defer { waved = wave }
        isLively = wasMoving || reach.isLively || along.isLively(now) || label.isMoving || frog.isPlaying(.hop) || frog.isAloft || grip != nil || hasPaper || mood == .leave || since < 0.6
        defer { isStale = false }
        return isStale || isLively || wave != waved || words != label.canvas.pixels || before != frogCanvas.pixels
    }

    private var waved = 0
    private var hung = CGRect.zero
    /// The sign says what it's doing, and stays out of its way.
    private func workAlong() {
        hang()
        // Everything around the sign is off limits for the frog itself.
        let f = label.frame.insetBy(dx: -3, dy: -3)
        if abs(f.minX - hung.minX) + abs(f.minY - hung.minY) + abs(f.width - hung.width) > 1 { hung = f; work.hands?.keepOff(there(f)) }
    }
    /// The stop button, as long as there's something to stop.
    var stopFrame: CGRect? { mood == .work ? label.stopFrame : nil }

    /// The bars on the label go with your voice, and so does its throat.
    private func listenAlong() {
        guard ear != nil else { return }
        frog.voice += (ears.level * 0.9 - frog.voice) * 0.35
        if now - barAt > 0.07 { barAt = now; bars.removeFirst(); bars.append(1 + Int((ears.level * 9).rounded())) }
        if ear == .stage { stage.heard = (hearing, bars, frog.voice) }
    }

    /// The end of what you've said, because that's where you are.
    private var hearing: String {
        if ears.isFetching { return "learning your language, one moment" }
        let g = ears.guess.trimmingCharacters(in: .whitespacesAndNewlines)
        return g.isEmpty ? "i'm listening" : g.count > 46 ? "..." + g.suffix(44).drop { $0 != " " } : g
    }

    private func caption() -> Label.Text {
        if ear != nil, ear != .stage { return .hearing(hearing, bars) }
        if mood == .work { return .sign(reach.isIdle && !reach.say.isEmpty ? reach.say : reach.words) }
        if let notice, now < notice.until { return .words(notice.text) }
        if grip?.isMoving == true { return .words("put me anywhere") }
        if !typed.isEmpty { return .asked(typed.count > 64 ? "..." + typed.suffix(60) : typed, hint) }
        let isBusy = froggy.isBusy && froggy.host === self
        switch mood {
        case .away, .leave, .work: return label.text
        case .watch: return .show(watchWords)
        case .hear: return .words("got it")
        case .nap: return .words(focus.line ?? "okay, i'm up")
        case .here: return .words(isPuzzled ? "" : "ask me anything")
        case .talk:
            if let g = Console.now { return .words(g.isOver ? "again?" : "go go go!") }
            if isNaming { return .words(along.name.isEmpty ? "what shall i call it?" : along.name) }
            if paper.isOpen, paper.kind == .settings { return .words(paper.hasMore ? "scroll for the rest" : "make me yours") }
            if paper.isOpen, paper.kind == .tricks { return .words(tricks.all.isEmpty ? "show me something" : "what shall i do?") }
            if paper.isOpen, paper.kind != .talk { return .words(paper.has("swap-me") ? "do you want it?" : paper.kind == .book ? "my notebook" : paper.has("start-watching") ? "i can't wait" : paper.has("allow-watching") ? "just one switch" : paper.has("typing") ? "press ⌘v" : paper.has("microphone") ? "i'm all ears" : "nice to meet you") }
            return .words(!froggy.requests.isEmpty && isBusy ? "yes or no?" : isBusy ? "esc to stop me" : paper.hasMore ? "scroll to read it all" : "ask me anything")
        case .aside:
            if !isReady, !isBusy, let newsLine { return .words(newsLine) }
            guard isReady else { return .words(talk.told.isEmpty ? "thinking" : talk.told.count > 40 ? talk.told.prefix(38) + "..." : talk.told) }
            let plain = talk.reply.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            return .words(plain.isEmpty || plain.count > 52 || plain.contains("\n") ? "done! click me" : plain)
        }
    }

    // MARK: Drawing

    func draw(into target: MTLTexture, isOver: Bool = false, then finish: (MTLCommandBuffer) -> Void) {
        renderer.draw(into: target, size: size, scale: scale, room: reach.isThere ? 8192 : 4096, isOver: isOver, then: finish) { pen in
            guard mood != .away else { return }
            reach.draw(pen, stage.pictures, size)
            along.draw(pen, now: now, calm: calm)
            paper.draw(pen, stage.pictures)
            if case .sign = label.text { ropes(pen) }
            pen.canvas(label.canvas, id: 0, at: label.top, pixel: label.size)
            pen.canvas(frogCanvas, id: 1, at: frog.screen(.zero, frog.pose()), pixel: frog.size)
            reach.drawTongue(pen, stage.pictures, frog)
        }
    }

    /// The sign hangs from the top of the screen.
    private func ropes(_ pen: Renderer.Pen) {
        let f = label.frame, u = label.size, rope = Color.packed(0xC9A66B), ink = Color.packed(Style.ink)
        pen.quads(stage.pictures) { out in
            var n = 0
            for x in [f.minX + f.width * 0.18, f.maxX - f.width * 0.18] {
                let x = (x / u).rounded() * u, high = f.minY + u
                out[n] = Quad(x: Float(x), y: Float(high / 2), width: Float(3 * u), height: Float(high), color: ink); n += 1
                // A twist in it, every few pixels.
                for k in 0..<Int((high / u / 2).rounded(.up)) { out[n] = Quad(x: Float(x), y: Float((Double(k) * 2 + 0.8) * u), width: Float(u), height: Float(1.5 * u), color: rope); n += 1 }
            }
            return n
        }
    }

    // MARK: For someone who listens

    var things: [Described] {
        guard mood != .away, mood != .leave else { return [] }
        let body = CGRect(x: frog.ground.x - 8 * frog.size, y: frog.ground.y - 13 * frog.size, width: 16 * frog.size, height: 13 * frog.size)
        var all = [Described(id: -1, name: mood == .aside ? "Frog. Show what it has" : mood == .watch ? "Frog. Click when you're done showing" : "Frog. Type to ask me anything", role: .button, frame: body) { [unowned self] in if mood == .watch { stopWatching() } else if mood == .aside { comeBack() } else { frog.play(.croak) } }]
        all.append(Described(id: -2, name: label.spoken, role: .staticText, frame: label.frame) {})
        if let stopFrame { all.append(Described(id: -3, name: "Stop", role: .button, frame: stopFrame) { [unowned self] in pressStop() }) }
        return all + (mood == .talk ? describePaper() : [])
    }
}
