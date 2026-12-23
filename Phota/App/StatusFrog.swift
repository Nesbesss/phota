import AppKit

/// The little frog in your menu bar. That's how you know it's there, and how you get back to Phota.
final class StatusFrog: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength), key: OneKey
    var onTeach: () -> Void = {}, onSetup: () -> Void = {}, onSettings: () -> Void = {}
    var onAsk: () -> Void = {}, onOpen: () -> Void = {}, onKey: () -> Void = {}
    /// How many things it has for you. Then there's a dot next to its face.
    var news = 0 { didSet { if (news > 0) != (oldValue > 0) { item.button?.image = StatusFrog.face(news > 0); item.button?.setAccessibilityLabel(news > 0 ? "Froggy has something for you" : "Froggy") } } }
    var onNews: () -> Void = {}
    /// A newer Phota, and the time you're focusing.
    var onUpdate: () -> Void = {}, updateName: () -> String? = { nil }, onFocus: () -> Void = {}, focusLine: () -> String? = { nil }
    /// The last thing you dictated.
    var lastSaid: () -> String = { "" }

    init(key: OneKey) {
        self.key = key
        super.init()
        item.button?.image = StatusFrog.face(false)
        item.button?.setAccessibilityLabel("Froggy")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
    }

    /// Drawn pixel by pixel, in whatever colour the menu bar likes.
    private static func face(_ hasNews: Bool) -> NSImage {
        let rows = ["..####.....####..", ".######...######.", ".##..##...##..##.", ".##..#######..##.", ".###############.", "#################", "#################", "##.............##", "#################", ".###############.", "...###########..."]
        let image = NSImage(size: CGSize(width: hasNews ? 22 : 17, height: 11), flipped: true) { _ in
            NSColor.black.setFill()
            if hasNews { CGRect(x: 19, y: 0, width: 3, height: 3).fill() }
            for (y, row) in rows.enumerated() { for (x, c) in row.enumerated() where c == "#" { CGRect(x: x, y: y, width: 1, height: 1).fill() } }
            return true
        }
        image.isTemplate = true
        return image
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, isOn: Bool = false, note: String? = nil, to menu: NSMenu) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self; i.state = isOn ? .on : .off
            if let note { i.subtitle = note }
            menu.addItem(i)
        }
        if news > 0 { add(news == 1 ? "Show What's New" : "Show \(news) New Things", #selector(showNews), to: menu); menu.addItem(.separator()) }
        if let v = updateName() { add("Update to Phota \(v)", #selector(update), to: menu); menu.addItem(.separator()) }
        add("Ask Froggy", #selector(ask), note: "Tap \(key.choice.name) in any app", to: menu)
        add("Talk Instead of Typing", nil, note: "Hold \(key.choice.name) and speak", to: menu)
        add("Teach Froggy a Trick", #selector(teach), note: "Show it once, then just say its name", to: menu)
        if let line = focusLine() { add("Stop Focusing", #selector(focus), note: line, to: menu) } else { add("Focus for 25 Minutes", #selector(focus), note: "Froggy naps next to you, and wakes you for a break", to: menu) }
        if !lastSaid().isEmpty { add("Copy What I Said Last", #selector(copyLast), to: menu) }
        menu.addItem(.separator())
        let holder = NSMenuItem(title: "Froggy's Key", action: nil, keyEquivalent: ""), keys = NSMenu()
        for c in OneKey.Choice.allCases { let i = NSMenuItem(title: c.name, action: #selector(choose(_:)), keyEquivalent: ""); i.target = self; i.representedObject = c.rawValue; i.state = key.choice == c ? .on : .off; keys.addItem(i) }
        holder.submenu = keys
        menu.addItem(holder)
        add("Come Along When My Mac Starts", #selector(toggleLogin), isOn: Login.isOn, to: menu)
        add("Settings", #selector(settings), to: menu)
        add("Set Up Froggy", #selector(setUp), to: menu)
        menu.addItem(.separator())
        add("Open Phota", #selector(open), to: menu)
        add("Quit Phota", #selector(quit), to: menu)
    }

    @objc private func ask() { onAsk() }
    @objc private func update() { onUpdate() }
    @objc private func focus() { onFocus() }
    @objc private func teach() { onTeach() }
    @objc private func setUp() { onSetup() }
    @objc private func settings() { onSettings() }
    @objc private func showNews() { onNews() }
    @objc private func open() { onOpen() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func toggleLogin() { Login.isOn.toggle() }
    @objc private func choose(_ sender: NSMenuItem) { if let c = (sender.representedObject as? String).flatMap(OneKey.Choice.init) { key.choice = c; onKey() } }
    @objc private func copyLast() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(lastSaid(), forType: .string) }
}
