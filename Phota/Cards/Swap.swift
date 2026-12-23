import AppKit
import ImageIO

/// A card you can give away. It's a picture of the card, so everybody can see what it is, and the card itself is hidden in
/// it. Drop that picture on Phota, and the card works.
enum Swap {
    /// Where the card sits in the picture: a part of a PNG that everyone else skips.
    private nonisolated static let mark = Array("phOt".utf8), start: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    private nonisolated static let most = 400_000

    // MARK: Giving

    /// What goes along: what's on the card, and nothing else. Not your photos, and not where you put it.
    static func picture(of c: Card) -> Data? {
        let look = Card(0, c.spec, data: c.data, fetched: c.fetched)
        look.calm = true
        _ = look.step(9, over: nil)
        guard let plain = png(poster(look, still: c.stillGame)) else { return nil }
        let j: JSON = ["phota": 1, "card": c.spec.json]
        return hide(j.data, in: plain)
    }

    /// The card on a night sky, with the frog below it that made it.
    private static func poster(_ c: Card, still: Canvas?) -> Canvas {
        let font = PixelFont.shared, foot = 27, side = 14
        let words = ["drop this on phota", "nesbesss.github.io/phota"], room = 24 + (words.map(font.width).max() ?? 0)
        let w = max(c.wide, room) + 2 * side, h = side + c.high + foot + 9
        var p = Canvas(width: w, height: h)
        for y in 0..<h { for x in 0..<w { p.set(x, y, 0x14172B) } }
        for n in 0..<(w * h / 260) {
            let x = Int(seeded(n, 1) * Double(w)), y = Int(seeded(n, 2) * Double(side + c.high + 8))
            p.set(x, y, seeded(n, 3) > 0.7 ? 0xFFE38A : 0x3B3F63)
        }
        let left = (w - c.wide) / 2
        for y in 0..<c.high { for x in 0..<c.wide { let b = c.canvas.pixels[y * c.canvas.width + x]; if b.w > 0 { p.set(left + x, side + y, bytes: b) } } }
        if let still, let f = c.gameWindow { for y in 0..<f.h { for x in 0..<f.w { let b = still.pixels[min(still.height - 1, y / f.k) * still.width + min(still.width - 1, x / f.k)]; if b.w > 0 { p.set(left + f.x + x, side + f.y + y, bytes: b) } } } }
        let top = side + c.high + 9, x0 = (w - room) / 2
        for (r, row) in Card.face.enumerated() { for (n, dot) in row.enumerated() { if let color = Card.faceColor(dot) { for a in 0..<2 { for b in 0..<2 { p.set(x0 + n * 2 + a, top + 2 + r * 2 + b, color) } } } } }
        font.write(words[0], x0 + 25, top + 1, Style.paper, on: &p)
        font.write(words[1], x0 + 25, top + 11, 0x8F93B8, on: &p)
        return p
    }

    private static func png(_ c: Canvas, times k: Int = 4) -> Data? {
        let w = c.width * k, h = c.height * k
        guard let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: Color.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let at = g.data?.assumingMemoryBound(to: SIMD4<UInt8>.self) else { return nil }
        for y in 0..<h { for x in 0..<w { at[y * w + x] = c.pixels[y / k * c.width + x / k] } }
        return g.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    private nonisolated static func hide(_ words: Data, in png: Data) -> Data? {
        // Right before the end of the picture.
        guard words.count < most, png.count > 20, Array(png.prefix(8)) == start, Array(png.suffix(8).prefix(4)) == Array("IEND".utf8) else { return nil }
        func four(_ n: UInt32) -> [UInt8] { [UInt8(n >> 24 & 255), UInt8(n >> 16 & 255), UInt8(n >> 8 & 255), UInt8(n & 255)] }
        let body = mark + Array(words)
        return png.dropLast(12) + Data(four(UInt32(words.count)) + body + four(sum(body))) + png.suffix(12)
    }

    /// The check at the end of every part of a PNG.
    private nonisolated static func sum(_ bytes: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for b in bytes { c ^= UInt32(b); for _ in 0..<8 { c = c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 } }
        return c ^ 0xFFFF_FFFF
    }

    // MARK: Getting one

    /// The card in this picture, if there is one. It can come from anyone, so nothing in there is taken for granted.
    nonisolated static func words(in path: String) -> JSON? {
        guard path.lowercased().hasSuffix(".png"), let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        guard let head = try? file.read(upToCount: 8), Array(head) == start else { return nil }
        // Part by part, and over the ones that aren't for us.
        for _ in 0..<4000 {
            guard let h = try? file.read(upToCount: 8), h.count == 8 else { return nil }
            let b = Array(h), long = Int(b[0]) << 24 | Int(b[1]) << 16 | Int(b[2]) << 8 | Int(b[3])
            if Array(b[4...]) == Array("IEND".utf8) { return nil }
            guard Array(b[4...]) == mark else {
                guard long < 1 << 30, let at = try? file.offset(), (try? file.seek(toOffset: at + UInt64(long) + 4)) != nil else { return nil }
                continue
            }
            guard long < most, let d = try? file.read(upToCount: long + 4), d.count == long + 4 else { return nil }
            let check = d.suffix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            guard sum(mark + Array(d.dropLast(4))) == check, let j = try? JSONDecoder().decode(JSON.self, from: d.dropLast(4)), j["phota"].number != nil else { return nil }
            return j["card"]
        }
        return nil
    }

    /// A name for the file, from the name of the card.
    static func file(_ c: Card) -> String {
        let plain = c.title.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }, words = String(plain).split(separator: " ").joined(separator: " ")
        return (words.isEmpty ? "a card" : String(words.prefix(40))) + " (phota card).png"
    }
}

extension CardSpec {
    /// What a card from someone else would do that you can't see right away: where it looks, what its buttons say to the frog,
    /// and what they open.
    var strings: [String] {
        var all: [String] = []
        if let s = source { all.append("it gets its numbers from \(URL(string: s.url)?.host() ?? s.url), \(s.often)") }
        for t in parts.flatMap(\.items) where !t.ask.isEmpty { all.append("\"\(t.text)\" asks me: \(t.ask)") }
        for t in parts.flatMap(\.items) where !t.open.isEmpty { all.append("\"\(t.text)\" opens \(t.open)") }
        if parts.contains(where: { $0.kind == .game && !$0.code.isEmpty }) { all.append("it's a game someone made. it runs in a closed box, and can't get at anything of yours") }
        if parts.contains(where: { $0.kind == .agenda }) { all.append("it shows your own calendar, on this mac only") }
        return all
    }

    /// Only links to the web may come along. Files and apps are different on every Mac.
    func fromAfar() -> CardSpec {
        var s = self
        for p in s.parts.indices { for i in s.parts[p].items.indices where !s.parts[p].items[i].open.hasPrefix("https://") { s.parts[p].items[i].open = "" } }
        for p in s.parts.indices where s.parts[p].kind == .buttons { s.parts[p].items.removeAll { $0.ask.isEmpty && $0.open.isEmpty } }
        s.parts.removeAll { $0.kind == .buttons && $0.items.isEmpty }
        s.isFolded = nil
        return s
    }
}

/// Giving a card away, and getting one from somebody else.
extension Host {
    func give(_ c: Card) {
        sounds.button()
        talk.card = c
        paper.foot = .init(title: "give \"\(c.title)\" away?", detail: "it becomes a picture with the card hidden in it. someone drops it on their phota, and it works there too. what's on the card goes along, and nothing else.", buttons: [.init(id: "send-card", title: "send it", isMain: true), .init(id: "save-card", title: "save it"), .init(id: "keep-mine", title: "never mind")])
    }

    /// The picture as a file, for whatever wants to send it.
    private func wrap(_ c: Card) -> URL? {
        guard let d = Swap.picture(of: c) else { return nil }
        let folder = FileManager.default.temporaryDirectory.appending(path: "phota-cards", directoryHint: .isDirectory), file = folder.appending(path: Swap.file(c))
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try? d.write(to: file, options: .atomic)) == nil ? nil : file
    }

    func press(swap id: String) -> Bool {
        switch id {
        case "give-card": if let c = talk.card { give(c) }
        case "send-card":
            guard let c = talk.card, let file = wrap(c) else { frog.play(.no); return true }
            sounds.button()
            share(file, paper.frame(ofButton: "send-card"))
        case "save-card":
            guard let c = talk.card, let file = wrap(c) else { frog.play(.no); return true }
            sounds.button()
            save(file) { [weak self] isFine in guard let self, isFine else { return }; self.sounds.put(); self.mention("there you go", for: 3); if self.talk.card === c, c.isKept { self.offerKept(c) } }
        case "keep-mine": sounds.button(); paper.foot = nil; if let c = talk.card { if c.isKept { offerKept(c) } else { offer() } }
        case "take-gift":
            guard let c = talk.card, c.isGift else { return true }
            paper.foot = nil
            if keep(c) { if c.spec.source != nil { shelf.look(c, now: true) } } else { offerGift(c) }
        case "leave-gift": sounds.answer(false); shelf.forget(talk.card); talk.card = nil; leaveTalk()
        case "go-ahead":
            guard let w = talk.wants else { paper.foot = nil; return true }
            talk.wants = nil; paper.foot = nil
            w.card.trusted.insert(w.words); shelf.changed(w.card)
            if w.isLink { sounds.button(); Task { await follow(w.words) } } else { talk.about = w.card; askFrog(w.words) }
        case "rather-not": sounds.answer(false); talk.wants = nil; paper.foot = nil; if let c = talk.card, c.isKept { offerKept(c) }
        default: return false
        }
        return true
    }

    private func save(_ file: URL, then done: @escaping (Bool) -> Void) {
        #if DEBUG
        if let to = UserDefaults.standard.string(forKey: "give-to") { try? FileManager.default.removeItem(atPath: to); return done((try? FileManager.default.copyItem(atPath: file.path, toPath: to)) != nil) }
        #endif
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]; panel.nameFieldStringValue = file.lastPathComponent
        panel.level = .modalPanel
        NSApp.activate()
        panel.begin { answer in
            guard answer == .OK, let to = panel.url else { return done(false) }
            try? FileManager.default.removeItem(at: to)
            done((try? FileManager.default.copyItem(at: file, to: to)) != nil)
        }
    }

    /// Someone gave you a card. You see what it is and what it does, before it does any of it.
    func receive(_ j: JSON) {
        enterTalk()
        paper.open(.talk, from: paperSpot)
        paper.begin("a card from someone else")
        paper.busy = nil
        frog.play(.gulp); sounds.gulp(2)
        guard let spec = try? CardSpec(j).fromAfar(), !spec.parts.isEmpty, Card(0, spec).high <= Card.tallest else { paper.say("there's a card in there, but i can't read it. maybe it's from a newer phota than me?"); return }
        let c = shelf.make(spec, data: nil)
        c.isGift = true
        talk.card = c; talk.about = nil
        talk.reply = ""
        frog.play(.spit); sounds.cards(1)
        paper.put(c, from: frog.mouth())
        offerGift(c)
        say("A card from someone else: \(c.title). Do you want to keep it?")
    }

    private func offerGift(_ c: Card) {
        let strings = c.spec.strings
        paper.foot = .init(title: "a present! do you want it?", detail: strings.isEmpty ? "it only shows what you see here." : strings.map { "- " + $0 }.joined(separator: "\n"), buttons: [.init(id: "take-gift", title: "keep it", isMain: true), .init(id: "leave-gift", title: "no thanks")])
    }

    /// A button on a card from someone else wants something. The first time, you hear what.
    func mayGift(_ c: Card, _ words: String, isLink: Bool) -> Bool {
        guard c.isGift, !c.trusted.contains(words) else { return true }
        talk.wants = (c, words, isLink)
        if !isTalking || !paper.isOpen || paper.kind != .talk || paper.frame(of: c) == nil {
            let from = shelf.frame(c)
            enterTalk(); paper.open(.talk, from: paperSpot)
            paper.put(c, from: CGPoint(x: from.midX, y: from.midY))
        }
        talk.card = c
        sounds.may()
        paper.foot = .init(title: isLink ? "this card wants to open a page" : "this card wants to ask me this", words: words, detail: "someone else made it, so have a look first.", buttons: [.init(id: "go-ahead", title: "go ahead", isMain: true), .init(id: "rather-not", title: "rather not")])
        return false
    }
}
