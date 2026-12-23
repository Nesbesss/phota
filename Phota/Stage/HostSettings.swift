import AppKit

/// One page with what you can choose: how the frog looks, what's behind it, and how it thinks.
extension Host {
    func showSettings() {
        let isNew = !(isTalking && paper.isOpen && paper.kind == .settings), models = Mind.Model.allCases, efforts = Mind.Effort.allCases
        enterTalk()
        typed = ""
        if isNew { sounds.paper(true) }
        func keys(_ use: Mind.Use) -> [Paper.Block] {
            let m = Mind[use]
            return [.choice(models.map(\.name), models.firstIndex(of: m.model)!), .small(m.model.about), .gap(5), .steps(efforts.map(\.rawValue), efforts.firstIndex(of: m.effort)!), .small("thinking: " + m.effort.about)]
        }
        /// A few names per line, so they fit. The chosen one is on one of them.
        func trays(_ names: [String], _ chosen: Int, _ each: Int) -> [Paper.Block] {
            stride(from: 0, to: names.count, by: each).map { .choice(Array(names[$0..<min(names.count, $0 + each)]), chosen - $0) }
        }
        let look = Looks.now
        let looks: [Paper.Block] = [.part("frog", "my colour")] + trays(Looks.Skin.allCases.map(\.rawValue), Looks.Skin.allCases.firstIndex(of: look.skin)!, 5)
            + [.part("clock", "my age")] + trays(Looks.Age.allCases.map(\.rawValue), Looks.Age.allCases.firstIndex(of: look.age)!, 4)
            + [.part("star", "what i wear")] + trays(Looks.Outfit.allCases.map(\.rawValue), Looks.Outfit.allCases.firstIndex(of: look.outfit)!, 4)
            + [.part("moon", "behind everything")] + trays(Looks.Scene.allCases.map(\.rawValue), Looks.Scene.allCases.firstIndex(of: look.scene)!, 4)
        var buttons = [Paper.Button(id: "leave", title: "done", isMain: true)]
        if Mind.Use.allCases.contains(where: { Mind[$0] != Mind() }) || look != Looks(photo: look.photo) { buttons.append(.init(id: "usual-mind", title: "back to normal")) }
        paper.open(.settings, from: paperSpot, [.title("settings")] + looks + [.part("gear", "how i think"), .small("which claude i think with, and how hard. smarter is slower, and uses more of your claude limits."), .part("computer", "when i use your mac")] + keys(.hands)
            + [.part("bulb", "for everything else")] + keys(.rest)
            + (Updater.isFromGitHub ? [.part("gift", "a newer me"), .choice(["look by yourself", "only when i ask"], Updater.isCurious ? 0 : 1), .small("once a day i ask github if there is one. i never swap myself without your yes.")] : []), foot: .init(buttons: buttons))
        if isNew { say("Settings") }
    }

    /// The keys on the page, in the order they're on it.
    private static var choices: [Choice] {
        Looks.Skin.allCases.map(Choice.skin) + Looks.Age.allCases.map(Choice.age) + Looks.Outfit.allCases.map(Choice.outfit) + Looks.Scene.allCases.map(Choice.scene)
            + [Mind.Use.hands, .rest].flatMap { u in Mind.Model.allCases.map { Choice.model(u, $0) } + Mind.Effort.allCases.map { Choice.effort(u, $0) } } + (Updater.isFromGitHub ? [.updates(true), .updates(false)] : [])
    }

    /// What someone who listens hears for a key.
    static func spoken(cap n: Int) -> String? {
        guard choices.indices.contains(n) else { return nil }
        func to(_ u: Mind.Use) -> String { u == .hands ? "Using your Mac: " : "Everything else: " }
        return switch choices[n] {
        case .skin(let s): "Colour: " + s.rawValue
        case .age(let a): "Age: " + a.rawValue
        case .updates(let b): b ? "Look for a newer Phota by itself" : "Only look for a newer Phota when I ask"
        case .outfit(let o): "Outfit: " + o.rawValue
        case .scene(let s): "Background: " + s.rawValue
        case .model(let u, let m): to(u) + m.name
        case .effort(let u, let e): to(u) + "effort " + e.rawValue
        }
    }

    func press(cap n: Int) {
        guard paper.kind == .settings else { return pressSetup(cap: n) }
        guard Self.choices.indices.contains(n) else { return }
        var looks = Looks.now
        switch Self.choices[n] {
        case .skin(let s): looks.skin = s
        case .age(let a): looks.age = a
        case .updates(let b): guard b != Updater.isCurious else { return }; Updater.isCurious = b; return chose()
        case .outfit(let o): looks.outfit = o
        // You pick the photo first. Pressing it again is how you pick another one.
        case .scene(.photo): return Looks.choosePhoto { [weak self] isFine in
            guard let self else { return }
            guard isFine else { self.mention("i can't read that one", for: 3); return }
            Looks.now.photo += 1; Looks.now.scene = .photo
            self.chose()
        }
        case .scene(let s): looks.scene = s
        case .model(let u, let v): var m = Mind[u]; m.model = v; return think(m, u)
        case .effort(let u, let v): var m = Mind[u]; m.effort = v; return think(m, u)
        }
        guard looks != Looks.now else { return }
        Looks.now = looks
        chose()
    }

    private func think(_ m: Mind, _ use: Mind.Use) {
        guard m != Mind[use] else { return }
        Mind[use] = m
        froggy.changeMind()
        chose()
    }

    /// Something is different now. The page may have been closed in the meantime.
    private func chose() {
        sounds.put()
        if !frog.isAloft { frog.hop(height: 12) }
        if paper.isOpen, paper.kind == .settings { showSettings() }
    }

    /// Back to how it was when you got it.
    func forgetSettings() {
        Looks.now = Looks(photo: Looks.now.photo)
        if Mind.Use.allCases.contains(where: { Mind[$0] != Mind() }) {
            for u in Mind.Use.allCases { Mind[u] = Mind() }
            froggy.changeMind()
        }
        sounds.reset()
        mention("just me again", for: 3)
        showSettings()
    }
}

/// One key on the page.
private enum Choice {
    case skin(Looks.Skin), age(Looks.Age), updates(Bool), outfit(Looks.Outfit), scene(Looks.Scene)
    case model(Mind.Use, Mind.Model), effort(Mind.Use, Mind.Effort)
}

extension Host {
    /// Whatever was below the settings comes back. True if there was something.
    @discardableResult func uncover() -> Bool {
        guard paper.isCovered else { return false }
        paper.uncover(busy: froggy.isBusy && froggy.host === self && talk.reply.isEmpty ? "" : nil)
        if talk.isBelow { talk.isBelow = false; offer() }
        return true
    }
}

extension Visitor {
    /// From the menu bar, wherever you are.
    func openSettings() {
        guard ![.work, .watch, .hear].contains(mood) else { return sounds.croak() }
        let isUp = mood != .away && mood != .leave
        if !isUp { stage.sounds.warmUp(); onShow(true); frog.calm = calm; paper.calm = calm; arrive(.here) }
        whenUp(isUp) { [unowned self] in showSettings(); onKeys(true) }
    }
}
