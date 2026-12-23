import AppKit

/// The first time, on the pond. Every page is short, everything can wait, and you can come back for it later.
extension Stage {
    private var checks: Checks { setup.checks }
    private var keyName: String { setup.key.choice.name }

    // MARK: Coming and going

    /// From the menu: once everything else has had its moment.
    func startSetup() { if scene != .setup { setup.isWanted = true } }

    /// Everything makes room, the water comes up, and the frog hops to the first pad.
    func beginSetup() {
        clearDesk()
        setup.begin()
        typed = ""; notice = nil; hint = ""
        setup.isArriving = true
        setup.pond.resize(size)
        setup.pond.open(setup.steps.count, at: setup.at, done: Set(setup.done.compactMap(setup.steps.firstIndex)))
        go(.setup)
        paper.resize(size, anchor: paperSpot)
        if frog.ground.x > 0 { label.place(perch, size: Style.perch.text, animated: !calm) }
        sounds.pond(true)
    }

    func setupStory(_ dt: Double) {
        let pond = setup.pond
        if calm, setup.isArriving {
            setup.isArriving = false
            label.place(perch, size: Style.perch.text, animated: false)
            frog.place(at: pond.rest, size: Style.perch.frog)
            return showSetup()
        }
        if setup.isArriving {
            // The first time it comes from outside, over a pad on the way. From the main menu, it's one hop.
            let isFar = frog.ground.x < 0 || since > 0.7 && frog.isPlaying(.hop) && frog.ground.x < pond.step.x + 2
            if passed(0.25, dt) { label.place(perch, size: Style.perch.text, animated: true) }
            if passed(0.70, dt) { if isFar { frog.hop(to: pond.step, size: Style.perch.frog, height: 170) } else { frog.hop(to: pond.rest, size: Style.perch.frog, height: 110) } }
            if passed(1.50, dt), abs(frog.ground.x - pond.rest.x) > 40 { frog.hop(to: pond.rest, size: Style.perch.frog, height: 100) }
        } else { frog.ride(pond.seat) }
        if let t = setup.opensAt, now >= t { setup.opensAt = nil; showSetup() }
    }

    /// Its feet touched something.
    func landOnPond() {
        let pond = setup.pond
        if frog.hopHeight > 20 { sounds.splash() }
        if setup.isArriving {
            guard abs(frog.ground.x - pond.rest.x) < 40 else { return pond.land(on: setup.at - 1) }
            setup.isArriving = false; setup.isHopping = true
        }
        pond.land(on: setup.at)
        if setup.isHopping { setup.isHopping = false; setup.opensAt = now + 0.12 }
    }

    /// Over the water to another pad. The paper folds up, and unfolds when it's there.
    private func hop(to i: Int) {
        guard i != setup.at, !setup.isHopping, !setup.isArriving, setup.opensAt == nil else { return }
        let far = Double(abs(i - setup.at))
        setup.rest()
        if paper.isOpen { paper.close(); sounds.paper(false) }
        setup.at = i; setup.asked = nil; setup.keep()
        typed = ""; notice = nil; paper.isCapDown = false
        frog.job = nil; frog.phones.goal = 0
        setup.pond.go(to: i)
        guard !calm else { return showSetup() }
        setup.isHopping = true
        frog.hop(to: setup.pond.rest, size: Style.perch.frog, height: 74 + min(90, far * 26))
    }

    private func goOn() { hop(to: setup.next(hasYes: froggy.notebook.hasYes)) }

    /// Something is done: its flower opens.
    private func bloom(_ s: Setup.Step) {
        guard setup.finish(s) else { return }
        sounds.bloom(setup.at)
        if !frog.isPlaying(.hop) { frog.play(.wake) }
    }

    /// The water goes down, and it hops back to where it lives.
    private func leaveSetup(_ state: Setup.State, hunting: Bool = false) {
        guard scene == .setup else { return }
        setup.rest()
        setup.state = state; setup.opensAt = nil; setup.isHopping = false; setup.isArriving = false
        // It said all there is to say about its key.
        Kept.store.set(true, forKey: "met")
        writeName()
        if paper.isOpen { paper.close(); sounds.paper(false) }
        typed = ""; notice = state == .later ? ("finish it later in the froggy menu", now + 5) : nil
        frog.job = nil; frog.phones.goal = 0
        setup.pond.close(); sounds.pond(false)
        // It hops out of the water. For that you need legs.
        if state != .later { Growth.did(.arrived) }
        leavePond(hunting: hunting)
    }

    // MARK: The pages

    /// What's on the pad it's sitting on. `again` if it's there already, and only something on it changed.
    func showSetup(again: Bool = false) {
        guard scene == .setup else { return }
        let step = setup.step, isNew = !hasPhotos, name = Setup.name.lowercased()
        var blocks: [Paper.Block] = [], buttons: [Paper.Button] = []
        func next(_ isDone: Bool) { buttons.append(isDone ? .init(id: "set-next", title: "next", isMain: true) : .init(id: "set-next", title: "skip this")) }
        switch step {
        case .hello:
            if !again { typed = Setup.name.isEmpty ? Setup.guess : Setup.name; setup.isGuess = true }
            let now = Setup.tidy(typed).lowercased()
            blocks = [.title(now.isEmpty ? "hi! i'm froggy." : "hi \(now)! i'm froggy."), .gap(2),
                      .text(isNew ? "i live on your mac. i find your photos, play your music, and help you with anything. **let me show you around.**" : "let's go through everything once. what's on already stays on."), .gap(2),
                      .text(now.isEmpty ? "what shall i call you?" : setup.isGuess ? "did i get your name right? just type if i didn't." : "nice name! press return when that's it.")]
            buttons = [.init(id: "set-name", title: now.isEmpty ? "no name, that's fine" : "that's me", isMain: true), .init(id: "set-later", title: "skip all this")]
        case .brain:
            let hasClaude = checks.has(.claude), isIn = checks.has(.login)
            blocks = [.title("first, my brain"), .gap(2),
                      .text("i think with **claude code**, with your own claude login. without it i still find your photos and play your music, but i can't answer you."), .gap(4),
                      .row(1, "claude code", hasClaude ? "it's on this mac" : "i can't find it on this mac yet", hasClaude ? .done : .todo, tag: hasClaude ? "" : "get it"),
                      .row(2, "your claude login", isIn ? "you're signed in" : "once, in the terminal", isIn ? .done : .todo, tag: isIn || !hasClaude ? "" : "sign in")]
            next(checks.canThink)
        case .terms:
            if froggy.notebook.hasYes {
                blocks = [.title("getting to know you"), .gap(2), .text("you said yes, so i learn how you work, quietly in the background."), .gap(2), .text("it's all in **my notebook**. you can read it, erase it, or stop me whenever you want.")]
                next(true)
            } else {
                blocks = terms
                buttons = [.init(id: "set-yes", title: "yes, learn my mac", isMain: true), .init(id: "set-next", title: "not now")]
            }
        case .key:
            blocks = [.title("call me from anywhere"), .gap(2),
                      .text("this is my key. **tap it** and i'm there, whatever app you're in. tap it again and i'm gone."), .gap(8),
                      .caps(OneKey.Choice.allCases.map(\.name), OneKey.Choice.allCases.firstIndex(of: setup.key.choice) ?? 0), .gap(4),
                      .small(setup.hasTapped ? "it works! from now on it does, everywhere." : "try it now, or click a key you like better.")]
            next(true)
        case .talk:
            let isOn = checks.has(.ears)
            blocks = [.title("or just talk to me"), .gap(2),
                      .text("**hold \(keyName)** and talk. in any app i type what you say, right where your cursor is. let go, and i stop listening."), .gap(4)]
            if isOn, !setup.heard.isEmpty { blocks += [.small("\"\(setup.heard)\""), .gap(2), .text("i heard you!")] } else {
                blocks.append(.row(3, "the microphone", isOn ? "i can hear you" : Ears.isAllowed == false && !Checks.isPretending ? "macos said no before" : "macos asks you once", isOn ? .done : .todo, tag: isOn ? "" : "let me hear you"))
                if isOn { blocks += [.gap(4), .text("try it: hold **\(keyName)** and say hello.")] }
            }
            next(isOn)
        case .hands:
            let hands = checks.has(.hands), eyes = checks.has(.eyes)
            blocks = [.title("my hands and my eyes"), .gap(2),
                      .text("so i can click, type and fill things in for you, and see what you see. **only when you ask.** esc always stops me."), .gap(4),
                      .row(1, "hands", hands ? "i can click and type" : "to click and type in your apps", hands ? .done : .todo, tag: hands ? "" : "switch on"),
                      .row(2, "eyes", eyes ? "i can look when you ask" : setup.tries > 0 ? "switched it on? then i need a fresh start" : "to look at your screen when you ask", eyes ? .done : .todo, tag: eyes ? "" : "switch on"),
                      .gap(3)]
            if !(hands && eyes) { blocks.append(.small("that's in the settings of your mac. switch on phota there, and come back to me.")) }
            if setup.tries > 0, !eyes { buttons.append(.init(id: "set-reopen", title: "open phota again", isMain: true)) }
            next(hands && eyes)
        case .along:
            let isOn = checks.has(.along)
            blocks = [.title(isOn ? "i come along" : "shall i come along?"), .gap(2),
                      .text((isOn ? "when your mac starts, i'm there. " : "when your mac starts, i could be there too. ") + "you only see a little frog in your menu bar, until you call me."), .gap(2),
                      .text("then i can also remind you of things, and make cards while you're away.")]
            buttons = isOn ? [.init(id: "set-next", title: "next", isMain: true), .init(id: "set-stay", title: "rather not")] : [.init(id: "set-come", title: "yes, come along", isMain: true), .init(id: "set-next", title: "not now")]
        case .end:
            if isNew {
                blocks = [.title(name.isEmpty ? "that's it! one last thing" : "that's it, \(name)! one last thing"), .gap(2),
                          .text("**your photos.** shall i go and look for them, everywhere on this mac? they stay right where they are.")]
                buttons = [.init(id: "set-photos", title: "find my photos", isMain: true), .init(id: "set-done", title: "later")]
            } else {
                blocks = [.title(name.isEmpty ? "that's it, you're all set!" : "you're all set, \(name)!"), .gap(2), .text("some things to try:"), .gap(1),
                          .text("- tap **\(keyName)** in any app, and ask me something\n- say **watch me**, and show me a trick\n- ask for a card, like **make me a card with the weather**")]
                buttons = [.init(id: "set-done", title: "let's go", isMain: true)]
            }
        }
        paper.open(.setup, from: paperSpot, blocks, foot: .init(buttons: buttons))
        guard !again else { return }
        sounds.paper(true)
        say(paper.read)
        // What was done before gets its flower the moment you see it.
        switch step {
        case .brain where checks.canThink, .terms where froggy.notebook.hasYes, .hands where checks.has(.hands) && checks.has(.eyes), .along where checks.has(.along): bloom(step)
        case .end: bloom(.end); sounds.tada(); setup.pond.cheerAll()
        default: break
        }
        setup.watch { [unowned self] in changed($0) }
    }

    /// Something was switched on, or off.
    private func changed(_ new: Set<Checks.Need>) {
        guard scene == .setup, paper.isOpen else { return }
        if !new.isEmpty { sounds.check(true); frog.play(.wake); notice = nil }
        if setup.step == .brain, checks.canThink { bloom(.brain) }
        if setup.step == .hands, checks.has(.hands), checks.has(.eyes) { bloom(.hands) }
        if setup.step == .along, checks.has(.along) { bloom(.along) }
        showSetup(again: true)
    }

    // MARK: What you do

    func pressMore(_ button: String) {
        if press(album: button) { return }
        guard scene == .setup else { return }
        switch button {
        case "set-name":
            Setup.name = Setup.tidy(typed)
            sounds.answer(true); bloom(.hello); goOn()
        case "set-next":
            sounds.button()
            if setup.step == .key { bloom(.key) }
            goOn()
        case "set-later": sounds.answer(false); leaveSetup(.later)
        case "set-yes":
            froggy.notebook.sayYes(); froggy.learner.start()
            sounds.answer(true); bloom(.terms); writeName(); goOn()
        case "set-come", "set-stay":
            Login.isOn = button == "set-come"
            #if DEBUG
            if button == "set-come" { Checks.pretend?.insert(.along) } else { Checks.pretend?.remove(.along) }
            #endif
            sounds.answer(button == "set-come")
            if button == "set-come" { bloom(.along); goOn() } else { Task { _ = await checks.look(for: [.along]); showSetup(again: true) } }
        case "set-reopen": sounds.button(); setup.keep(); Checks.reopen()
        case "set-photos": sounds.answer(true); leaveSetup(.done, hunting: true)
        case "set-done": sounds.answer(true); leaveSetup(.done)
        default: break
        }
    }

    func pressSetup(row id: Int) {
        guard scene == .setup else { return }
        switch (setup.step, id) {
        case (.brain, 1) where !checks.has(.claude): setup.asked = .claude; press(button: "get")
        case (.brain, 2) where checks.has(.claude) && !checks.has(.login): setup.asked = .login; press(button: "sign in")
        case (.talk, 3) where !checks.has(.ears): setup.asked = .ears; checks.ask(for: .ears)
        case (.hands, 1) where !checks.has(.hands): setup.asked = .hands; checks.ask(for: .hands)
        case (.hands, 2) where !checks.has(.eyes): setup.asked = .eyes; checks.ask(for: .eyes); setup.tries += 1; showSetup(again: true)
        default: return
        }
        sounds.button()
    }

    func pressSetup(cap n: Int) {
        guard scene == .setup, OneKey.Choice.allCases.indices.contains(n), OneKey.Choice.allCases[n] != setup.key.choice else { return }
        setup.key.choice = OneKey.Choice.allCases[n]
        setup.onKey()
        setup.hasTapped = false
        sounds.put()
        showSetup(again: true)
    }

    /// Its key went down, or came up again. The one on the paper moves along.
    func holdCap(_ isDown: Bool) { if scene == .setup, setup.step == .key, paper.isOpen { paper.isCapDown = isDown } }

    /// You tapped its key.
    func tapInSetup() {
        guard paper.isOpen, !setup.isHopping else { return }
        guard setup.step == .key else { frog.play(.croak); return sounds.croak() }
        setup.hasTapped = true
        bloom(.key)
        frog.hop(height: 26); sounds.croak()
        showSetup(again: true)
    }

    func heardInSetup(_ words: String) {
        guard scene == .setup, setup.step == .talk, paper.isOpen else { return }
        setup.heard = words.count > 90 ? words.prefix(88) + "..." : words
        bloom(.talk)
        frog.hop(height: 26); sounds.found()
        showSetup(again: true)
    }

    func clickSetup(_ p: CGPoint) {
        switch paper.hit(p) {
        case .button(let id): press(button: id)
        case .row(let id): pressSetup(row: id)
        case .cap(let n): pressSetup(cap: n)
        case nil:
            if frog.contains(p) { frog.play(.croak); return sounds.croak() }
            // Back to a pad where you've been, or to the next one.
            if let i = setup.pond.pad(at: p), i < setup.at { hop(to: i) }
        default: break
        }
    }

    /// True if the key meant something.
    func setupKey(_ code: UInt16, _ text: String, _ isLetter: Bool) -> Bool {
        guard paper.isOpen, !setup.isHopping else { return true }
        switch code {
        case 53: sounds.answer(false); leaveSetup(.later)
        // Nobody says yes to the terms by accident.
        case 36, 76: if let b = paper.foot?.buttons.first(where: \.isMain) ?? paper.foot?.buttons.first, b.id != "set-yes" { press(button: b.id) }
        case 123 where setup.step != .hello: if setup.at > 0 { hop(to: setup.steps[setup.at - 1] == .terms && !checks.canThink && !froggy.notebook.hasYes ? setup.at - 2 : setup.at - 1) }
        case 125, 126: paper.scroll(by: code == 125 ? -48 : 48)
        case 51 where setup.step == .hello: if !typed.isEmpty { typed.removeLast(); setup.isGuess = false; sounds.erase(); showSetup(again: true) }
        case _ where setup.step == .hello && isLetter:
            // The name it filled in is a guess. Your first letter takes its place.
            if setup.isGuess { typed = ""; setup.isGuess = false }
            guard typed.count < 24, !(typed.isEmpty && text == " ") else { return true }
            typed += text; sounds.type(); showSetup(again: true)
        default: break
        }
        return true
    }

    // MARK: Small things

    func setupCaption() -> Label.Text {
        if setup.isArriving { return .words(since < 1.4 ? "" : "hello there") }
        if let notice, now < notice.until { return .words(notice.text) }
        switch setup.step {
        case .hello: return typed.isEmpty ? .words("type your name") : .asked(typed.lowercased(), "return: that's me")
        case .brain: return .words(checks.canThink ? "i'm thinking already" : checks.has(.claude) ? "waiting for your login" : "waiting for claude code")
        case .terms: return .words(froggy.notebook.hasYes ? "nice to know you" : paper.hasMore ? "scroll to read it all" : "nice to meet you")
        case .key: return .words(setup.hasTapped ? "that's the one!" : "tap \(keyName.lowercased())")
        case .talk: return .words(!setup.heard.isEmpty ? "loud and clear" : checks.has(.ears) ? "hold \(keyName.lowercased())" : "i'm all ears")
        case .hands: return .words(checks.has(.hands) && checks.has(.eyes) ? "all switched on" : setup.asked != nil ? "i'm waiting here" : "only when you ask")
        case .along: return .words(checks.has(.along) ? "see you tomorrow" : "i wake up when you do")
        case .end: return .words("all set!")
        }
    }

    /// What it wears for what it's talking about.
    func setupJob() -> Frog.Job? {
        guard paper.isOpen, !setup.isHopping, setup.opensAt == nil else { return nil }
        frog.phones.goal = setup.step == .talk ? 1 : 0
        // You're pointing at it, so it pays attention.
        if pointer.map(frog.contains) ?? false { return nil }
        return switch setup.step {
        case .hello: .asking
        case .brain: checks.canThink ? .thinking : nil
        case .terms: .reading
        case .hands: .searching
        case .along: checks.has(.along) ? nil : .sleeping
        case .end: .conjuring
        case .key, .talk: nil
        }
    }

    /// Only once it may write anything down at all.
    private func writeName() {
        let book = froggy.notebook, start = "They want to be called "
        guard book.hasYes, !Setup.name.isEmpty else { return }
        let words = start + Setup.name + "."
        guard !book.notes.contains(where: { $0.text == words }) else { return }
        for n in book.notes where n.text.hasPrefix(start) { book.erase(n.id) }
        _ = try? book.write(words, on: .you)
    }

    /// The pads and what's on them, for someone who listens.
    func describeSetup() -> [Described] {
        let names: [Setup.Step: String] = [.hello: "hello", .brain: "its brain", .terms: "getting to know you", .key: "its key", .talk: "talking", .hands: "its hands and eyes", .along: "coming along", .end: "all set"]
        return describePaper() + setup.steps.indices.filter { $0 <= setup.at }.map { i in
            Described(id: -900 - i, name: "Step \(i + 1) of \(setup.steps.count), \(names[setup.steps[i]] ?? "")" + (setup.done.contains(setup.steps[i]) ? ", done" : ""), role: .button, frame: setup.pond.frame(i)) { [unowned self] in hop(to: i) }
        }
    }
}
