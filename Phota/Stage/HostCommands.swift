import AppKit

/// Things you say that the frog does right away, without thinking about them.
extension Host {
    /// True if it did it.
    func obey(_ words: String) -> Bool {
        guard let c = Command(words) else { return false }
        typed = ""
        if let trick = tricks.called(words)?.trick, trick.name == words.lowercased() { return false }
        // For these you don't need any paper. It wasn't unfolded yet, so everything comes back.
        switch c { case .update, .focus, .wakeUp, .booth: if isTalking, !paper.isOpen { leaveTalk() }; default: break }
        switch c {
        case .update: askUpdate()
        case .focus(let n): startFocus(n)
        case .wakeUp: guard focus.isOn else { return false }; endFocus()
        case .cleanUp: tidyPhotos()
        case .memories: showMemory()
        case .game(let name): bringGame(name)
        case .games: showGames()
        case .today: bringDay()
        case .booth: openBooth()
        }
        return true
    }

    /// Your day on a card. The one you have already, or a new one.
    func bringDay() {
        guard let c = shelf.cards.first(where: \.hasAgenda) ?? (try? CardSpec(["title": "today", "color": "paper", "icon": "calendar", "size": "medium", "parts": [["type": "agenda"]]])).map({ shelf.make($0, data: nil) }) else { return }
        lay(c, asked: "what's on today?")
        if Agenda.shared.isAllowed == nil { Task { if await Agenda.shared.ask() { sounds.found() } } }
    }

    /// For the frog's own tool: one photo, by its place or by what's on it, as pixel art in its room.
    func developPhoto(_ input: JSON) async -> Wire.Answer {
        let words = input["photo"].text ?? "", blocks = switch input["pixels"].text ?? "" { case "small": Booth.sizes[0]; case "big": Booth.sizes[2]; default: Booth.sizes[1] }
        var image: CGImage?, name = "photo"
        if words.hasPrefix("/") || words.hasPrefix("~") {
            let p = froggy.manners.full(words)
            guard FileManager.default.fileExists(atPath: p), Manners.isPicture(p), !froggy.manners.isSecret(p) else { return .no("There's no picture there.") }
            name = (p as NSString).lastPathComponent
            image = await Task.detached { Booth.open(p) }.value
        } else {
            guard let found = await photos(words) else { return .no("The photos aren't ready yet. They need a moment after the first start.") }
            guard let i = found.first else { return .said("No photo of that.") }
            image = await best(i); name = words
        }
        guard let image else { return .no("That picture can't be opened.") }
        let file = Booth.place(name, in: froggy.room)
        guard await Task.detached(operation: { Booth.write(Booth.develop(image, blocks: blocks), to: file) }).value else { return .no("It can't be saved.") }
        Growth.did(.pixeled)
        if !isDiscreet { if !isTalking || !paper.isOpen || paper.kind != .talk { enterTalk(); paper.open(.talk, from: paperSpot) }; frog.play(.spit); sounds.look() }
        showFiles([file.path])
        return .said("It's on the screen, and saved as \(file.path). One short line from you is enough.")
    }

    /// The right page of System Settings.
    func settings(_ page: String) {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "home") != nil || UserDefaults.standard.string(forKey: "film") != nil { return }
        #endif
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + page) { NSWorkspace.shared.open(url) }
    }

    /// Buttons that belong to any of these. True if it was one.
    func press(new id: String) -> Bool {
        if press(swap: id) || press(update: id) || press(focus: id) { return true }
        if id.hasPrefix("game ") { bringGame(String(id.dropFirst(5))); return true }
        return false
    }
}
