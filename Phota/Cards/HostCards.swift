import AppKit

/// The cards the frog makes, wherever it's talking to you.
extension Host {
    var shelf: CardShelf { froggy.shelf }

    // MARK: What the frog can do with them

    func makeCard(_ input: JSON) async -> Wire.Answer {
        let wanted = input["replaces"].number.map { Int($0) }, old = wanted.flatMap(shelf.card)
        if let wanted, old == nil { return .no("There's no card \(wanted). See_cards shows you which ones there are.") }
        let draft: Froggy.Draft
        do { draft = try await froggy.draft(input) } catch { return .no(error.words) }
        let spec = draft.spec, data = draft.data

        let c: Card
        if let old { old.become(spec, data: data, fetched: data == nil ? nil : .now); shelf.changed(old); c = old } else { c = shelf.make(spec, data: data) }
        talk.card = c
        if !isDiscreet {
            if !isTalking || !paper.isOpen || paper.kind != .talk { enterTalk(); paper.open(.talk, from: paperSpot) }
            frog.play(.spit); sounds.cards(1)
        }
        paper.put(c, from: frog.mouth())
        if !isDiscreet { offer() }
        let state = c.isKept ? "It's on their home screen, and changed there too." : "There's a button below it to keep it."
        let note = "This is card \(c.number), on the screen now. \(state)\(data == nil ? "" : " It says: \(c.spoken).") Only make a new version if something really looks wrong. Otherwise say one short line that isn't on the card."
        return draft.look.png.map { .sees($0, "image/png", note: note) } ?? .said(note)
    }

    func keepCard(_ input: JSON) -> Wire.Answer {
        let found: Card? = if let n = input["number"].number { shelf.card(Int(n)) } else { talk.card ?? shelf.loose }
        guard let c = found else { return .no("There's no card like that. Make one first.") }
        if c.isKept { return .said("Card \(c.number) is on their home screen already.") }
        guard keep(c) else { return .no("The home screen is full, with \(CardShelf.most) cards. Ask which one may go.") }
        return .said("Card \(c.number) is on their home screen now, and they see it. A few words from you are enough.")
    }

    func removeCard(_ input: JSON) -> Wire.Answer {
        guard let n = input["number"].number, let c = shelf.card(Int(n)), c.isKept else { return .no("There's no card with that number on the home screen. See_cards shows you which ones there are.") }
        let plan = froggy.jobs.job(for: c)
        shelf.remove(c)
        sounds.erase()
        return .said("Card \(c.number), \(c.title), is off the home screen.\(plan.map { " Plan \($0.id), \($0.name), stops with it." } ?? "") If they regret it, keep_card with that number brings it back.")
    }

    // MARK: Keeping

    /// "Save that", "keep it", "bewaar die kaart". For that you don't need Claude.
    static func isKeep(_ words: String) -> Bool {
        words.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .,!")).wholeMatch(of: #/(?:(?:ok|okay|yes|yeah|please|ja|oke|omg|cool|nice|can you|and)[ ,]+)*(?:(?:save|keep|pin|bewaar|hou)(?: (?:it|that|this|the|dat|deze|die|dit|hem|het))?(?: (?:card|one|widget|kaart|kaartje))?(?: (?:to|on|op) (?:the|my|mijn|het) (?:home ?screen|menu|main menu|startscherm))?|(?:put|add|pin|zet) (?:it|that|this|hem|die|dat)(?: (?:card|one|widget|kaart|kaartje))? (?:to|on|op) (?:the|my|mijn|het) (?:home ?screen|menu|main menu|startscherm))(?:[ ,]+(?:please|thanks|alsjeblieft))?/#) != nil
    }

    /// "I want it back", right after you took one off.
    static func isBack(_ words: String) -> Bool {
        words.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .,!")).wholeMatch(of: #/(?:(?:no|oh|oops|wait|sorry|actually|please|froggy|i|ik)[ ,]+)*(?:want (?:it|that|that card) back|undo(?: (?:it|that))?|(?:bring|put|get|give) (?:it|that|that card|the card) back|wil (?:hem|het|die) terug)(?:[ ,]+(?:please|alsjeblieft))?/#) != nil
    }

    @discardableResult
    func keep(_ c: Card) -> Bool {
        guard shelf.keep(c) else { frog.play(.no); mention("the home screen is full", for: 4); return false }
        sounds.keep(); Growth.did(.kept)
        say("\(c.title) is on your home screen")
        hasKept(c)
        return true
    }

    /// The buttons below a card.
    func offer() {
        guard paper.isOpen, paper.kind == .talk, paper.foot == nil, froggy.requests.isEmpty else { return }
        if let j = talk.job.flatMap(jobs.job) { return offerPlan(j) }
        if let t = (talk.learned ?? talk.offered).flatMap(tricks.trick) { return offer(t) }
        if talk.shows != nil { return paper.foot = .init(buttons: [.init(id: "teach", title: "watch me", isMain: true), .init(id: "leave", title: "not now")]) }
        guard let c = talk.card else { return }
        if !c.isKept { paper.foot = .init(buttons: [.init(id: "keep-card", title: "keep it", isMain: true), .init(id: "give-card", title: "give it away")]) }
    }

    /// A card you kept, up close. Tell the frog what should be different.
    func show(kept c: Card, from p: CGPoint) {
        enterTalk()
        sounds.paper(true)
        paper.open(.talk, from: paperSpot)
        paper.put(c, from: p)
        talk.card = c; talk.about = c; talk.reply = ""
        offerKept(c)
        say(c.spoken)
    }

    func offerKept(_ c: Card) {
        paper.foot = .init(buttons: (c.canRenew ? [.init(id: "renew-card", title: "update it")] : []) + [.init(id: "give-card", title: "give it away"), .init(id: "take-off", title: "take it off"), .init(id: "leave", title: "close")])
    }

    func renew(_ c: Card) {
        sounds.button()
        guard c.spec.source != nil else { talk.about = c; return askFrog("update this card") }
        mention("looking", for: 20)
        shelf.look(c, now: true) { [weak self] isFine in
            guard let self else { return }
            if isFine { c.appear(); self.sounds.found(); self.mention("fresh!", for: 2) } else { self.frog.play(.no); self.mention("i can't reach it now", for: 3) }
        }
    }

    func takeOff(_ c: Card) {
        let isMine = froggy.jobs.job(for: c) != nil
        shelf.remove(c)
        sounds.reset()
        talk.card = nil; talk.about = nil
        leaveTalk()
        mention(isMine ? "gone, and i won't make it again" : "gone. say if you want it back", for: 5)
    }

    // MARK: What's on them works

    func press(_ c: Card, _ hit: Card.Hit) {
        let wasDone = c.isAllDone, old = c.size.height
        switch c.press(hit) {
        case .changed:
            if case .check = hit { sounds.check(c.isDone(hit)) } else { sounds.count(c.amount(hit)) }
            shelf.changed(c)
            say(c.name(of: hit))
            // Everything's done! That's worth a jump.
            if !wasDone, c.isAllDone { frog.play(.wake); frog.hop(height: 34); sounds.found() }
        case .ask(let words): guard mayGift(c, words, isLink: false) else { return }; sounds.button(); talk.about = c; askFrog(words)
        case .open(let what): guard mayGift(c, what, isLink: true) else { return }; sounds.button(); Task { await follow(what) }
        case .play: play(c)
        case .join(let link): sounds.button(); Task { await follow(link) }
        case .calendar:
            sounds.button()
            guard Agenda.shared.isAllowed == nil else { settings("Privacy_Calendars"); return }
            Task { if await Agenda.shared.ask() { sounds.found() } else { frog.play(.no) } }
        case .photo: if !c.photos.isEmpty { openPhotos(c.photos, called: c.wantsPhotos ?? c.title) }
        case .folded:
            sounds.count(c.isFolded ? 0 : 5)
            shelf.refit(c, from: old)
            if paper.isOpen, let f = paper.frame(of: c) { paper.put(c, from: CGPoint(x: f.midX, y: f.midY)) }
            say(c.isFolded ? "\(c.title), folded" : c.spoken)
        case .nothing: break
        }
    }

    /// What you hear and can press, for someone who listens.
    func describe(_ c: Card, id: Int, frame: (Card.Hit) -> CGRect, all: CGRect, press body: @escaping @MainActor () -> Void) -> [Described] {
        [Described(id: id, name: c.spoken, role: .button, frame: all, press: body)] + c.hits.filter { frame($0) != .zero }.enumerated().map { n, h in
            Described(id: id - 1 - n, name: c.name(of: h), role: { if case .check = h { .checkBox } else { .button } }(), frame: frame(h)) { [unowned self] in press(c, h) }
        }
    }
}

extension Card {
    /// Things you fill in yourself don't get old.
    var canRenew: Bool { spec.source != nil || !spec.parts.contains { [.checks, .counter, .countdown, .clock, .photos, .drawing, .lyrics, .agenda, .game].contains($0.kind) } }
    var isAllDone: Bool {
        let boxes = spec.parts.filter { $0.kind == .checks }.flatMap(\.items), counters = spec.parts.filter { $0.kind == .counter && (Double($0.of) ?? 0) > 0 }
        return !(boxes.isEmpty && counters.isEmpty) && boxes.allSatisfy(\.isDone) && counters.allSatisfy { (Double($0.value) ?? 0) >= Double($0.of)! }
    }
    func isDone(_ hit: Hit) -> Bool { if case .check(let p, let i) = hit { spec.parts[p].items[i].isDone } else { false } }
    /// Up is a high tone, down a low one.
    func amount(_ hit: Hit) -> Int {
        switch hit { case .more(let p), .less(let p): let q = spec.parts[p]; return Int(((Double(q.value) ?? 0) / q.step).rounded()); default: return 0 }
    }

    /// How it looks, for the frog.
    var png: Data? {
        let k = 2, w = canvas.width * k, h = canvas.height * k
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: Color.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let at = c.data?.assumingMemoryBound(to: SIMD4<UInt8>.self) else { return nil }
        for y in 0..<h { for x in 0..<w { at[y * w + x] = canvas.pixels[y / k * canvas.width + x / k] } }
        return c.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }
}
