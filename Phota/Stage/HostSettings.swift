import AppKit

/// One page with what you can choose about the frog's thinking.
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
        var buttons = [Paper.Button(id: "leave", title: "done", isMain: true)]
        if Mind.Use.allCases.contains(where: { Mind[$0] != Mind() }) { buttons.append(.init(id: "usual-mind", title: "back to normal")) }
        paper.open(.settings, from: paperSpot, [.title("settings"), .small("which claude i think with, and how hard. smarter is slower, and uses more of your claude limits."), .part("computer", "when i use your mac")] + keys(.hands)
            + [.part("bulb", "for everything else")] + keys(.rest), foot: .init(buttons: buttons))
        if isNew { say("Settings") }
    }

    /// The keys on the page, in the order they're on it.
    private static var choices: [(use: Mind.Use, model: Mind.Model?, effort: Mind.Effort?)] {
        [Mind.Use.hands, .rest].flatMap { u in Mind.Model.allCases.map { (u, $0, nil) } + Mind.Effort.allCases.map { (u, nil, $0) } }
    }

    /// What someone who listens hears for a key.
    static func spoken(cap n: Int) -> String? {
        guard choices.indices.contains(n) else { return nil }
        let k = choices[n]
        return (k.use == .hands ? "Using your Mac: " : "Everything else: ") + (k.model?.name ?? "effort \(k.effort!.rawValue)")
    }

    func press(cap n: Int) {
        guard paper.kind == .settings else { return pressSetup(cap: n) }
        guard Self.choices.indices.contains(n) else { return }
        let k = Self.choices[n]
        var m = Mind[k.use]
        if let v = k.model { m.model = v }
        if let v = k.effort { m.effort = v }
        guard m != Mind[k.use] else { return }
        Mind[k.use] = m
        froggy.changeMind()
        sounds.put()
        if !frog.isAloft { frog.hop(height: 12) }
        showSettings()
    }

    /// Back to how it was when you got it.
    func forgetSettings() {
        for u in Mind.Use.allCases { Mind[u] = Mind() }
        froggy.changeMind()
        sounds.reset()
        mention("\(Mind().model.name), \(Mind().effort.rawValue)", for: 3)
        showSettings()
    }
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
