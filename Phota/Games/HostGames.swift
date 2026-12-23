import AppKit

/// Playing a game that's on a card, wherever that card is.
extension Host {
    func play(_ c: Card) {
        // It's running already, so a click is a button of the game.
        if c.isPlaying { c.console?.tap(); return }
        typed = ""
        c.onBeep = { [weak self] in self?.sounds.game($0) }
        c.onOver = { [weak self, weak c] score, isBest in
            guard let self, let c else { return }
            guard isBest else { self.frog.play(.no); return self.say("Game over. \(score)") }
            Growth.did(.played)
            self.shelf.changed(c)
            self.frog.play(.wake); if !self.frog.isAloft { self.frog.hop(height: 34) }
            self.sounds.found(); self.say("A new best score. \(score)")
        }
        sounds.button()
        c.startGame()
        say("Playing \(c.title). Escape stops it")
    }

    /// You clicked somewhere else, so you're done playing.
    func quitGame(at p: CGPoint, onDesk: Bool) {
        guard Console.now != nil else { return }
        if onDesk, let c = shelf.card(at: p), c.isPlaying, case .game? = shelf.hit(c, p) { return }
        if paper.isOpen, case .card(let n, .game)? = paper.hit(p), paper.card(n).isPlaying { return }
        Console.now?.stop()
    }

    /// "Play snake." It has that one ready. The card you kept, or else a new one.
    func bringGame(_ name: String) {
        let mine = shelf.cards.first { $0.spec.parts.contains { $0.kind == .game && $0.code.isEmpty && $0.text == name } }
        let look = Console.about(name)
        guard let c = mine ?? (try? CardSpec(["title": .text(name), "color": .text(look.color), "size": "medium", "parts": [["type": "game", "text": .text(name)]]])).map({ shelf.make($0, data: nil) }) else { return }
        lay(c, asked: "play \(name)")
        Task { [weak self, weak c] in try? await Task.sleep(for: .milliseconds(650)); if let self, let c, self.paper.isOpen, self.paper.frame(of: c) != nil, !c.isPlaying { self.play(c) } }
    }

    /// A card it had ready, on its paper.
    func lay(_ c: Card, asked words: String) {
        listen()
        enterTalk()
        if !paper.isOpen || paper.kind != .talk { sounds.paper(true) }
        uncover()
        paper.open(.talk, from: paperSpot)
        paper.begin(words)
        paper.busy = nil
        talk.reply = ""; talk.moveOn(); talk.about = nil; talk.isHome = false
        frog.play(.spit); sounds.cards(1)
        paper.put(c, from: frog.mouth())
        talk.card = c
        if c.isKept { offerKept(c) } else { offer() }
        say(c.spoken)
    }

    func showGames() {
        listen(); enterTalk()
        uncover()
        paper.open(.talk, from: paperSpot)
        paper.begin("let's play")
        paper.busy = nil
        talk.reply = ""; talk.moveOn(); talk.card = nil
        sounds.paper(true)
        paper.say("pick one! or tell me what you want, and i'll make it: **make me a game where a cat jumps over boxes**.")
        paper.foot = .init(buttons: Console.ready.enumerated().map { .init(id: "game " + $1, title: $1, isMain: $0 == 0) })
    }
}
