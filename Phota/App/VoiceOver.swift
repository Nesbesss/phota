import AppKit

/// The stage is one big picture, so this tells VoiceOver (and other helpers) what's in it.
class PixelView: NSView {
    /// It has to be the same object every time VoiceOver asks.
    private var heard: [Int: NSAccessibilityElement] = [:]
    /// Everything on the screen that has a name.
    var things: [Described] { [] }
    var name: String { "Phota" }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { name }

    override func accessibilityChildren() -> [Any]? {
        var known: [Int: NSAccessibilityElement] = [:]
        let all = things.map { thing in
            let element = heard[thing.id] as? Thing ?? Thing()
            element.press = thing.press
            element.setAccessibilityParent(self)
            element.setAccessibilityRole(thing.role)
            element.setAccessibilityEnabled(true)
            if thing.role == .staticText { element.setAccessibilityValue(thing.name) } else { element.setAccessibilityLabel(thing.name) }
            element.setAccessibilityFrameInParentSpace(CGRect(x: thing.frame.minX, y: bounds.height - thing.frame.maxY, width: thing.frame.width, height: thing.frame.height))
            known[thing.id] = element
            return element
        }
        heard = known
        return all
    }

    nonisolated override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        MainActor.assumeIsolated {
            guard let window else { return Sent<Any?>(value: nil) }
            let p = convert(window.convertPoint(fromScreen: point), from: nil)
            return Sent<Any?>(value: zip(things, accessibilityChildren() ?? []).first { $0.0.frame.contains(p) }?.1 ?? self)
        }.value
    }

    /// Reads something out loud, if someone is listening.
    func announce(_ text: String) {
        guard NSWorkspace.shared.isVoiceOverEnabled, let window else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}

private nonisolated final class Thing: NSAccessibilityElement {
    var press: @MainActor () -> Void = {}
    override func accessibilityPerformPress() -> Bool {
        let press = press
        MainActor.assumeIsolated { press() }
        return true
    }
}

struct Described { var id: Int, name: String, role: NSAccessibility.Role, frame: CGRect, press: @MainActor () -> Void }

extension Host {
    /// What's on the paper.
    func describePaper() -> [Described] {
        guard paper.isOpen else { return [] }
        var all: [Described] = []
        if !paper.read.isEmpty { all.append(Described(id: -300, name: paper.read, role: .staticText, frame: paper.frame) {}) }
        if let f = paper.foot, !f.title.isEmpty { all.append(Described(id: -301, name: [f.title, f.words, f.detail].filter { !$0.isEmpty }.joined(separator: "\n"), role: .staticText, frame: paper.frame) {}) }
        for (n, t) in paper.things.enumerated() where paper.frame(ofThing: n) != .zero { all.append(Described(id: -400 - n, name: "Open \(t.name)", role: .button, frame: paper.frame(ofThing: n)) { [unowned self] in openThing(n) }) }
        for r in paper.rows where r.frame != .zero {
            all.append(Described(id: -500 - r.id * 2, name: r.name, role: .button, frame: r.frame) { [unowned self] in press(row: r.id, at: nil) })
            if paper.kind == .tricks { all.append(Described(id: -501 - r.id * 2, name: "Forget \(r.name)", role: .button, frame: CGRect(x: r.frame.maxX - 48, y: r.frame.minY, width: 44, height: r.frame.height)) { [unowned self] in press(row: r.id, at: CGPoint(x: paper.frame.maxX - 20, y: r.frame.midY)) }) }
        }
        for (n, c) in paper.caps.enumerated() where c.frame != .zero {
            all.append(Described(id: -700 - n, name: (paper.kind == .settings ? Self.spoken(cap: n) : nil).map { $0 + (c.isChosen ? ", chosen" : "") } ?? c.name, role: .radioButton, frame: c.frame) { [unowned self] in press(cap: n) })
        }
        for s in paper.steps where s.frame != .zero { all.append(Described(id: -800 - s.id, name: "Cross out: \(s.name)", role: .button, frame: s.frame) { [unowned self] in crossOut(s.id) }) }
        for (n, c) in paper.cards { all += describe(c, id: -5000 - n * 40, frame: { [unowned self] in paper.frame(ofCard: n, $0) }, all: paper.frame(of: c) ?? .zero) {} }
        for (n, b) in (paper.foot?.buttons ?? []).enumerated() { all.append(Described(id: -350 - n, name: b.title, role: .button, frame: paper.frame(ofButton: b.id)) { [unowned self] in press(button: b.id) }) }
        return all
    }
}

extension Stage {

    /// Everything on the screen that has a name.
    var things: [Described] {
        let body = CGRect(x: frog.ground.x - 8 * frog.size, y: frog.ground.y - 13 * frog.size, width: 16 * frog.size, height: 13 * frog.size)
        var all = [Described(id: -1, name: scene == .wall ? "Frog. Take the photos back" : scene == .menu || scene == .songs ? "Frog. Type to ask me anything" : scene == .talk || scene == .setup ? "Frog" : "Frog. Find my photos", role: .button, frame: body) { [unowned self] in click(at: CGPoint(x: frog.ground.x, y: frog.ground.y - 4 * frog.size)) }]
        all.append(Described(id: -2, name: label.spoken, role: .staticText, frame: label.frame) {})
        if deck.isOpen {
            all.append(Described(id: -30, name: box.song.map { "\(box.isPlaying ? "Playing" : "Paused"): \($0.title) by \($0.artist). Find another song" } ?? "Find a song", role: .button, frame: deck.frame(of: .words)) { [unowned self] in press(.words) })
            for (n, (part, name)) in [(Deck.Part.back, "Previous song"), (.play, box.isPlaying ? "Pause" : "Play"), (.next, "Next song")].enumerated() {
                all.append(Described(id: -31 - n, name: name, role: .button, frame: deck.frame(of: part)) { [unowned self] in press(part) })
            }
        }
        if scene == .menu {
            for (n, c) in menu.cards.enumerated() { all.append(Described(id: -100 - n, name: "\(c.name), \(c.all.count) photos", role: .button, frame: menu.frame(n)) { [unowned self] in choose(n) }) }
            for c in froggy.shelf.cards { all += describe(c, id: -9000 - c.number * 40, frame: { [unowned self] in froggy.shelf.frame(c, of: $0) }, all: froggy.shelf.frame(c)) { [unowned self] in openCard(c) } }
            all.append(Described(id: -4, name: froggy.notebook.hasYes ? "Notebook. What the frog knows about you" : "Let the frog get to know you", role: .button, frame: book.frame) { [unowned self] in showBook() })
            if hat.isOpen { all.append(Described(id: -5, name: "Top hat. \(tricks.all.count) tricks", role: .button, frame: hat.frame) { [unowned self] in showTricks() }) }
            all.append(Described(id: -6, name: "Settings", role: .button, frame: cog.frame) { [unowned self] in showSettings() })
            if desk.isChanged { all.append(Described(id: -3, name: "Put everything back", role: .button, frame: desk.button) { [unowned self] in putBack() }) }
        }
        if scene == .songs, songs.isOpen {
            for (n, c) in songs.covers.enumerated() { all.append(Described(id: -200 - n, name: "Play \(c.song.title) by \(c.song.artist)", role: .button, frame: songs.frame(n)) { [unowned self] in pick(n) }) }
        }
        if scene == .talk { all += describePaper() }
        if scene == .setup { all += describeSetup() }
        guard scene == .wall else { return all }
        if let i = preview.item {
            if !preview.isMovie { all.append(Described(id: -7, name: isDeveloped ? "Bigger pixels" : "Make it pixels", role: .button, frame: body) { [unowned self] in pixelate() }) }
            if isDeveloped { all.append(Described(id: -8, name: studio.saved == nil ? "Keep the pixel art" : "Show it in the Finder", role: .button, frame: label.frame) { [unowned self] in keepPrint() }) }
            all.append(Described(id: i, name: spoken(i), role: .image, frame: preview.frame) { [unowned self] in click(at: CGPoint(x: 2, y: 2)) })
        } else {
            // A screen can hold thousands. The first hundred that are visible are enough to get going; arrow keys reach the rest.
            let first = wall.firstRow * wall.layout.columns
            for slot in first..<max(first, min(first + 100, wall.order.count)) {
                let i = wall.order[slot]
                guard let frame = wall.frame(of: i) else { continue }
                if dinner.isOn, case .words(let why, _) = dinnerLine(i) { all.append(Described(id: i, name: spoken(i) + ". " + why + ". Keep it", role: .button, frame: frame) { [unowned self] in spare(i) }); continue }
                all.append(Described(id: i, name: spoken(i), role: .button, frame: frame) { [unowned self] in open(i) })
            }
        }
        return all
    }
}
