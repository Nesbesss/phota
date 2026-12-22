import AppKit

/// One key does it all, in any app: tap it and the frog is there, hold it and it listens. It's a key that does nothing
/// by itself, so it's never in the way, and macOS lets every app know about those without asking you anything.
final class OneKey {
    enum Choice: String, CaseIterable {
        case command, option, control, globe
        var code: UInt16 { switch self { case .command: 54; case .option: 61; case .control: 62; case .globe: 63 } }
        var flag: NSEvent.ModifierFlags { switch self { case .command: .command; case .option: .option; case .control: .control; case .globe: .function } }
        /// What it says on the key, for the menu and for the frog.
        var name: String { switch self { case .command: "Right ⌘"; case .option: "Right ⌥"; case .control: "Right ⌃"; case .globe: "fn" } }
        var spoken: String { switch self { case .command: "right command"; case .option: "right option"; case .control: "right control"; case .globe: "fn" } }
    }

    var choice = Choice(rawValue: Kept.store.string(forKey: "key") ?? "") ?? .command { didSet { Kept.store.set(choice.rawValue, forKey: "key"); isDown = false; isHeld = false } }
    var onTap: () -> Void = {}, onHold: () -> Void = {}, onLetGo: () -> Void = {}
    /// You pressed something else with it, so it was a shortcut all along.
    var onNeverMind: () -> Void = {}
    /// It goes down, and up again.
    var onDown: (Bool) -> Void = { _ in }

    static let patience = 0.24
    private var watchers: [Any] = [], since = 0.0, isHeld = false, clock: Timer?
    private var isDown = false { didSet { if isDown != oldValue { onDown(isDown) } } }

    func start() {
        watchers = [
            NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] e in MainActor.assumeIsolated { self?.changed(e) } },
            NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] e in MainActor.assumeIsolated { self?.changed(e) }; return e },
        ].compactMap { $0 }
    }

    private func changed(_ e: NSEvent) {
        #if DEBUG
        // A test copy only listens to the test, and never to you.
        if UserDefaults.standard.string(forKey: "home") != nil, e.cgEvent?.getIntegerValueField(.eventSourceUserData) != 4242 { return }
        #endif
        let flags = e.modifierFlags.intersection([.command, .option, .control, .shift, .function])
        guard e.keyCode == choice.code else {
            // Another one of these keys goes down as well: that's a shortcut.
            if isDown, !flags.subtracting(choice.flag).isEmpty { giveUp() }
            return
        }
        if flags.contains(choice.flag) { if flags == choice.flag, !isDown { press() } } else if isDown { release() }
    }

    private func press() {
        isDown = true; isHeld = false
        since = ProcessInfo.processInfo.systemUptime
        clock?.invalidate()
        let clock = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(clock, forMode: .common)
        self.clock = clock
    }

    private var past: Double { ProcessInfo.processInfo.systemUptime - since }
    /// Since you pressed it, you've also typed, clicked or scrolled.
    private var isShortcut: Bool {
        #if DEBUG
        // In a test, what you do meanwhile doesn't count.
        if UserDefaults.standard.string(forKey: "home") != nil { return false }
        #endif
        return  [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel].contains { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) < past } }

    private func tick() {
        guard isDown else { return }
        if isShortcut { return giveUp() }
        if !isHeld, past > OneKey.patience { isHeld = true; onHold() }
        // macOS doesn't always say that you let go, for example when the screen gets locked.
        #if DEBUG
        if UserDefaults.standard.string(forKey: "home") != nil { return }
        #endif
        if isHeld, past > 1, !NSEvent.modifierFlags.contains(choice.flag) { release() }
    }

    private func release() {
        clock?.invalidate(); isDown = false
        if isHeld { isHeld = false; onLetGo() } else if !isShortcut { onTap() }
    }

    private func giveUp() {
        clock?.invalidate(); isDown = false
        if isHeld { isHeld = false; onNeverMind() }
    }
}
