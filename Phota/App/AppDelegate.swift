import AppKit
import Metal

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow!
    private var view: StageView!
    private var visitor: Visitor!, panel: VisitorPanel!, status: StatusFrog!
    private let key = OneKey()
    private let options = UserDefaults.standard

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if let words = options.string(forKey: "agent") { NSApp.setActivationPolicy(.prohibited); return Tryout.run(words) }
        #endif
        guard let device = MTLCreateSystemDefaultDevice(),
              let shaders = try? String(contentsOf: Bundle.main.url(forResource: "Shaders", withExtension: "msl")!, encoding: .utf8),
              let svg = try? Data(contentsOf: Bundle.main.url(forResource: "frog", withExtension: "svg")!)
        else { fatalError("Phota is missing one of its own files.") }
        let renderer: Renderer
        do { renderer = try Renderer(device: device, shaders: shaders) } catch { fatalError("Shaders.msl: \(error.localizedDescription)") }
        let isQuiet = Login.isWhy, stage = Stage(renderer: renderer, frog: svg, quietly: isQuiet)
        stage.calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(lookChanged), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)

        #if DEBUG
        // For testing: other folders, no Photos library, a plain window, or no window at all.
        if let folders = options.string(forKey: "folders") { stage.folders = folders.split(separator: ":").map(String.init); stage.withPhotos = false }
        if options.bool(forKey: "calm") { stage.calm = true }
        if options.string(forKey: "film") != nil { NSApp.setActivationPolicy(.prohibited); return Film.run(stage, options, visitor: options.bool(forKey: "visit") ? Visitor(stage: stage, frog: svg) : nil) }
        #endif

        stage.sounds.warmUp()
        NSApp.mainMenu = Menus.make()
        view = StageView(stage: stage, device: device)
        makeWindow()
        meetVisitor(Visitor(stage: stage, frog: svg))
        // Your Mac brought it along. Then it waits quietly until you call.
        if isQuiet { NSApp.setActivationPolicy(.accessory) } else { show() }
    }

    private func makeWindow() {
        let screen = NSScreen.main?.frame.size ?? CGSize(width: 1440, height: 900)
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: screen.width * 0.8, height: screen.height * 0.8), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Phota"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = .black
        window.appearance = NSAppearance(named: .darkAqua)
        window.collectionBehavior = [.fullScreenPrimary]
        window.minSize = CGSize(width: 900, height: 620)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.delegate = self
        window.center()
        #if DEBUG
        if let n = options.string(forKey: "screen").flatMap(Int.init), NSScreen.screens.indices.contains(n) {
            let room = NSScreen.screens[n].frame
            window.setFrame(CGRect(x: room.midX - 480, y: room.midY - 320, width: 960, height: 640), display: false)
        }
        #endif
    }

    /// Phota's own window, on the whole screen.
    private func show() {
        #if DEBUG
        // Only the frog, for a test.
        if options.bool(forKey: "nowindow") { NSApp.setActivationPolicy(.accessory); return }
        #endif
        view.stage.wake()
        if options.bool(forKey: "windowed") {
            window.orderFrontRegardless()
            view.isRunning = true
            return
        }
        NSApp.setActivationPolicy(.regular)
        let isNew = !window.isVisible
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        if isNew, !window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
    }

    /// The frog in every app: its own see-through window, the key you call it with, and its face in the menu bar.
    private func meetVisitor(_ visitor: Visitor) {
        self.visitor = visitor
        let screen = VisitorView(visitor: visitor)
        panel = VisitorPanel(view: screen)
        panel.delegate = screen
        visitor.openPhota = { [unowned self] in show() }
        visitor.isPhotaInFront = { [unowned self] in NSApp.isActive && window.isKeyWindow }
        visitor.isStageAsleep = { [unowned self] in !window.isVisible || !view.isVisible || !view.isRunning }
        visitor.keyName = key.choice.name
        view.stage.lend = { [unowned self, unowned visitor] in await visitor.takeOver(from: view.stage, $0) }
        view.stage.watch = { [unowned visitor] in visitor.teach($0) }
        let setup = view.stage.setup
        setup.key = key
        setup.isOutside = { [unowned self] in !window.isVisible || !view.isVisible }
        setup.guide = { [unowned visitor] in visitor.guide($0) }
        setup.thank = { [unowned visitor] in visitor.thank() }
        setup.hush = { [unowned visitor] in visitor.hush() }
        setup.onKey = { [unowned self, unowned visitor] in visitor.keyName = key.choice.name }
        key.onDown = { [unowned self] in view.stage.holdCap($0) }
        key.onTap = { [unowned self] in if visitor.mood != .watch, visitor.isPhotaInFront() { view.stage.greet() } else { visitor.tap() } }
        key.onHold = { visitor.hold() }
        key.onLetGo = { visitor.letGo() }
        key.onNeverMind = { visitor.neverMind() }
        key.start()
        status = StatusFrog(key: key)
        status.onAsk = { visitor.tap() }
        status.onTeach = { [unowned visitor] in visitor.teach("") }
        status.onSettings = { [unowned self, unowned visitor] in if visitor.isPhotaInFront() { view.openSettingsIfFree() } else { visitor.openSettings() } }
        status.onOpen = { [unowned self] in show() }
        status.onSetup = { [unowned self] in show(); view.stage.startSetup() }
        status.onKey = { [unowned self] in visitor.keyName = key.choice.name }
        status.lastSaid = { visitor.lastSaid }
        status.onNews = { [unowned self] in if visitor.isPhotaInFront() { view.stage.showNews() } else { visitor.tap() } }
        status.onUpdate = { [unowned self, unowned visitor] in if visitor.isPhotaInFront() { view.stage.askUpdate() } else { show(); view.stage.whenReady { [unowned self] in view.stage.askUpdate() } } }
        status.updateName = { [unowned self] in if case .ready(let r) = view.stage.updater.state { r.version } else { nil } }
        status.onFocus = { [unowned self, unowned visitor] in let host: any Host = visitor.isPhotaInFront() ? view.stage : visitor; if host.focus.isOn { host.endFocus() } else { host.startFocus(25) } }
        status.focusLine = { [unowned self] in view.stage.focus.isOn ? view.stage.focus.line : nil }
        view.stage.updater.start()
        view.stage.froggy.jobs.onUnread = { [unowned self] in status.news = $0 }
        status.news = view.stage.froggy.jobs.unread.count
    }

    @objc private func lookChanged() { view?.stage.calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    // The show starts when the screen is really full.
    func windowDidEnterFullScreen(_ notification: Notification) { view.isRunning = true }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { view.isRunning = true }
    func windowDidChangeOcclusionState(_ notification: Notification) { view.isVisible = window.occlusionState.contains(.visible) }

    /// Without its window it's only the frog, so it leaves the Dock. It's still in the menu bar, and one key away.
    func windowWillClose(_ notification: Notification) { if !options.bool(forKey: "windowed") { NSApp.setActivationPolicy(.accessory) } }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { if !window.isVisible { show() }; return true }
    func applicationWillTerminate(_ notification: Notification) { visitor?.ears.cancel(); view?.stage.pictures.save(); view?.stage.froggy.stop() }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
}

enum Menus {
    static func make() -> NSMenu {
        let bar = NSMenu()
        func menu(_ title: String, _ items: [NSMenuItem]) {
            let holder = NSMenuItem(), menu = NSMenu(title: title)
            menu.items = items
            holder.submenu = menu
            bar.addItem(holder)
        }
        func item(_ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = modifiers
            return i
        }
        menu("Phota", [
            item("About Phota", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), .separator(),
            item("Check for Updates…", #selector(StageView.checkForUpdates(_:))), item("Settings…", #selector(StageView.openSettings(_:)), ","), .separator(),
            item("Hide Phota", #selector(NSApplication.hide(_:)), "h"), item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]), .separator(),
            item("Quit Phota", #selector(NSApplication.terminate(_:)), "q"),
        ])
        menu("Photo", [item("Open in Default App", #selector(StageView.openElsewhere(_:)), "o"), item("Show in Finder", #selector(StageView.reveal(_:)), "r"), .separator(), item("Make It Pixels", #selector(StageView.makePixels(_:)), "e"), item("Copy", #selector(StageView.copy(_:)), "c"), .separator(), item("This Day, Back Then", #selector(StageView.memories(_:))), item("Clean Up My Photos", #selector(StageView.cleanUp(_:)))])
        menu("View", [
            item("Bigger", #selector(StageView.bigger(_:)), "+"), item("Smaller", #selector(StageView.smaller(_:)), "-"), item("Show Everything", #selector(StageView.showEverything(_:)), "0"), .separator(),
            item("Put Everything Back", #selector(StageView.putBack(_:)), "0", [.command, .option]), .separator(),
            item("Sound Effects", #selector(StageView.toggleSound(_:)), "s", [.command, .option]), .separator(),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        menu("Froggy", [item("Notebook", #selector(StageView.openNotebook(_:)), "n"), item("Tricks", #selector(StageView.openTricks(_:)), "t"), item("Watch Me", #selector(StageView.watchMe(_:)), "t", [.command, .shift]), item("Focus for 25 Minutes", #selector(StageView.focusNow(_:)), "f", [.command, .shift]), .separator(), item("Set Up Froggy", #selector(StageView.setUp(_:))), .separator(), item("New Conversation", #selector(StageView.newTalk(_:)), "n", [.command, .shift]), .separator(), item("Paste", #selector(StageView.paste(_:)), "v")])
        // Arrow keys, the way a menu wants them.
        let left = String(UnicodeScalar(NSLeftArrowFunctionKey)!), right = String(UnicodeScalar(NSRightArrowFunctionKey)!), up = String(UnicodeScalar(NSUpArrowFunctionKey)!), down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        menu("Music", [
            item("Play", #selector(StageView.playPause(_:)), "p"), item("Next Song", #selector(StageView.nextSong(_:)), right), item("Previous Song", #selector(StageView.previousSong(_:)), left), .separator(),
            item("Louder", #selector(StageView.louder(_:)), up), item("Softer", #selector(StageView.softer(_:)), down), .separator(),
            item("Find a Song", #selector(StageView.findSong(_:)), "f"),
        ])
        let window = [item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), item("Close", #selector(NSWindow.performClose(_:)), "w")]
        menu("Window", window)
        return bar
    }
}
