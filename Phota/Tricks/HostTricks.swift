import AppKit

/// Tricks: you show the frog something once, or tell it, and from then on you only have to say its name.
extension Host {
    var tricks: Tricks { froggy.tricks }

    // MARK: Its tools

    func learnTrick(_ input: JSON) async -> Wire.Answer {
        let old = input["replaces"].number.map { Int($0) }
        if let old, tricks.trick(old) == nil { return .no("There's no trick \(old). See_tricks shows you which ones there are.") }
        guard old != nil || tricks.all.count < Trick.most else { return .no("You know \(Trick.most) tricks already, and that's the most. Ask which one you may forget.") }
        let trick: Trick
        do { trick = try Trick(input, id: old ?? tricks.nextID) } catch { return .no("That trick isn't right yet:\n" + error.words) }
        if let same = tricks.all.first(where: { $0.name == trick.name && $0.id != old }) { return .no("There's a trick called \(same.name) already, number \(same.id). If this is a better version of it, send replaces with that number. Otherwise pick another name.") }
        // You'll go there by yourself, so they should know where.
        let new = trick.links.filter { !HandRules.mayVisit($0, isKnown: froggy.knows($0)) && !CardSource.isKnown($0) }
        if !new.isEmpty {
            guard await froggy.ask4("may i open \(new.count == 1 ? "this page" : "these pages") when i do this?", trick.name, new.prefix(6).joined(separator: "\n")) else { return .no("The user said no to that. Learn it without those pages.") }
        }
        tricks.add(trick, replacing: old)
        Growth.did(.learned)
        // A better way it found while it was busy with it. You don't have to do anything for that.
        guard talk.trick == nil else { return .said("Saved. Next time you do it this way.") }
        talk.learned = trick.id
        sounds.scribble()
        return .said("Learned, as number \(trick.id). From now on they only have to say \"\(trick.name)\". Below your words they see the name, what it does step by step, and buttons to try it or to forget it. So one or two short lines from you are enough\(trick.asks.isEmpty ? "" : ", with what you'll ask them every time").")
    }

    func doTrick(_ input: JSON) -> Wire.Answer {
        guard let t = input["number"].number.flatMap({ tricks.trick(Int($0)) }) else { return .no("There's no trick with that number. See_tricks shows you which ones there are.") }
        begin(t)
        return .said(t.recipe)
    }

    func seeTricks() -> Wire.Answer {
        .said(tricks.all.isEmpty ? "None yet. They can say \"watch me\" and show you something, or just tell you." : tricks.all.map { t in "\(t.id) \"\(t.name)\", done \(t.count) times. What they read:\n\(t.steps.map { "  - " + $0 }.joined(separator: "\n"))\nHow:\n\(t.how)" + (t.asks.isEmpty ? "" : "\nAsk: " + t.asks.joined(separator: "; ")) }.joined(separator: "\n\n"))
    }

    func forgetTrick(_ input: JSON) -> Wire.Answer {
        guard let t = input["number"].number.flatMap({ tricks.trick(Int($0)) }) else { return .no("There's no trick with that number. See_tricks shows you which ones there are.") }
        froggy.forget(t)
        sounds.erase()
        return .said("Forgotten: \(t.name).")
    }

    // MARK: Doing one

    /// It puts on its top hat.
    private func begin(_ t: Trick) { talk.trick = t; froggy.trust(t.links) }

    /// What you'd say to get this one.
    static func order(_ t: Trick) -> String { ["the", "my", "a", "an", "that", "de", "het", "een", "mijn"].contains(t.name.split(separator: " ").first.map(String.init) ?? "") ? "do " + t.name : t.name }

    func perform(_ t: Trick) { askFrog(Self.order(t), doing: t) }

    /// Ta-da.
    func bow(after t: Trick) {
        tricks.did(t.id)
        talk.bow = now + 1.9
        sounds.tada()
        if !frog.isAloft { frog.hop(height: 30) }
    }

    // MARK: Something new

    /// The trick it just learned, below its words. Or one it could do for you now.
    func offer(_ t: Trick) {
        let isNew = talk.learned == t.id
        guard isNew else { return paper.foot = .init(buttons: [.init(id: "do-trick", title: "do it", isMain: true), .init(id: "leave", title: "not now")]) }
        var buttons = [Paper.Button(id: "do-trick", title: "do it now", isMain: true)]
        // It's called after a day, and you probably don't want to think of it yourself.
        if let day = Tricks.weekday(in: t.name), !jobs.all.contains(where: { $0.trick == t.id }) { buttons.append(.init(id: "plan-trick", title: "every \(Job.longNames[day - 1])")) }
        buttons.append(.init(id: "drop-trick", title: "forget it"))
        paper.foot = .init(words: t.name, detail: t.steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"), buttons: buttons)
    }

    /// True if it was one of these buttons.
    func press(trick id: String) -> Bool {
        let t = (talk.learned ?? talk.offered).flatMap(tricks.trick)
        switch id {
        case "do-trick": guard let t else { paper.foot = nil; return true }; sounds.button(); perform(t)
        case "plan-trick":
            guard let t, let day = Tricks.weekday(in: t.name) else { return true }
            // The same time as now, because this is when you do it.
            let c = Calendar.current.dateComponents([.hour, .minute], from: Jobs.now), minute = (c.hour ?? 9) * 60 + (c.minute ?? 0) / 15 * 15
            guard var job = try? Job(["name": .text(t.name), "say": .text("shall i do \(t.name)?"), "time": .text(String(format: "%02d:%02d", minute / 60, minute % 60)), "days": [.text(Job.dayNames[day - 1])]], id: jobs.nextID, now: Jobs.now) else { return true }
            job.trick = t.id
            jobs.add(job)
            sounds.answer(true)
            talk.learned = nil; talk.job = job.id
            offerPlan(job)
        case "drop-trick": if let t { froggy.forget(t) }; talk.learned = nil; paper.foot = nil; sounds.reset(); mention("okay, forgotten", for: 2.5)
        case "teach": sounds.button(); teach(talk.shows ?? "")
        case "all-tricks": sounds.button(); showTricks()
        case "undo-trick": if let gone = talk.forgot { talk.forgot = nil; tricks.add(gone); sounds.keep(); showTricks() }
        default: return false
        }
        return true
    }

    // MARK: My tricks

    /// Everything it can do for you, on one page.
    func showTricks() {
        guard froggy.notebook.hasYes else { return showTerms() }
        let isNew = !(isTalking && paper.isOpen && paper.kind == .tricks), all = tricks.all
        enterTalk()
        typed = ""
        if isNew { sounds.paper(true); talk.forgot = nil }
        talk.shows = nil
        var buttons = [Paper.Button(id: "teach", title: all.isEmpty ? "watch me" : "teach me one", isMain: true)]
        if talk.forgot != nil { buttons.append(.init(id: "undo-trick", title: "bring it back")) }
        buttons.append(.init(id: "leave", title: "close"))
        paper.open(.tricks, from: paperSpot, all.isEmpty ? [
            .title("teach me a trick"),
            .text("something you do again and again? **show me once.** i watch what you click and fill in, and after that you only have to say its name."),
            .gap(2),
            .text("or just tell me: **when i say \"start my day\", open my mail and play something quiet.**"),
        ] : [.title("my tricks"), .small("click one, or say its name wherever you are"), .gap(5)] + all.map { .row($0.id, $0.name, $0.age(now: .now), .play, tag: "do it", erases: true) }, foot: .init(buttons: buttons))
        if isNew { say(all.isEmpty ? "Teach me a trick" : "My tricks. \(all.count)") }
    }

    /// You clicked one, or the cross behind it.
    func press(row id: Int, at p: CGPoint?) {
        guard paper.kind == .tricks else { return pressSetup(row: id) }
        guard let t = tricks.trick(id) else { return }
        guard let p, paper.isOnCross(p) else { sounds.button(); return perform(t) }
        talk.forgot = t
        froggy.forget(t)
        sounds.erase()
        showTricks()
    }

    /// Words that are about tricks, so nobody has to think about them. True if they were.
    func isAboutTricks(_ words: String) -> Bool {
        if Tricks.isPage(words) { showTricks(); return true }
        if let name = Tricks.isShowing(words) { teach(name); return true }
        return false
    }

    /// What happens when you press return, if it's about a trick.
    func trickHint(_ words: String) -> String? {
        if Mind.isPage(words) { return "return: settings" }
        if let c = Command(words), c != .wakeUp || focus.isOn { return "return: " + c.promise }
        guard froggy.notebook.hasYes else { return nil }
        if let t = tricks.called(words)?.trick { return "return: " + t.name }
        return Tricks.isShowing(words) != nil ? "return: watch me" : Tricks.isPage(words) ? "return: my tricks" : nil
    }
}

extension Trick {
    /// For the frog, when it has to do this now.
    nonisolated var recipe: String {
        "This is the trick \"\(name)\", number \(id). You wrote it down when they taught it to you. Do all of it now, right away. Don't explain it first, and don't ask what they mean. If something looks different than you wrote down, find your way, and save the better version afterwards with learn_trick and replaces \(id).\n\(how)" + (asks.isEmpty ? "" : "\nThis is different every time. Work it out if you can, and otherwise ask them before you begin: " + asks.joined(separator: "; "))
    }
}
