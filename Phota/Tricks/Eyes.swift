import AppKit
import ApplicationServices

/// Something that watches what you do: the real one, or a pretend one for films.
protocol Watching: AnyObject {
    /// You did something. Where it is, is counted from the top left of your first screen.
    var onSight: (Sight) -> Void { get set }
    /// You're somewhere it shouldn't look. Or not anymore.
    var onPrivate: (Bool) -> Void { get set }
    func start()
    /// You're done. It takes one last look at the box you were typing in.
    func stop() async
}

/// Watches along while you show the frog how you do something. It remembers which buttons you press and what ends up in
/// the boxes you fill in. It takes no pictures, it doesn't follow the letters you type, and it looks away from passwords,
/// apps for passwords, and terminals. It sees nothing before you say so, and nothing after.
final class Eyes: Watching {
    var onSight: (Sight) -> Void = { _ in }, onPrivate: (Bool) -> Void = { _ in }
    private var monitors: [Any] = [], clock: Timer?, down: (at: CGPoint, time: Double)?
    private let began = ProcessInfo.processInfo.systemUptime
    private let gaze: Gaze
    private var isPrivate = false
    private var time: Double { ProcessInfo.processInfo.systemUptime - began }

    init() {
        var only: pid_t?
        #if DEBUG
        // A test only looks at its own window.
        only = UserDefaults.standard.string(forKey: "watch-only").flatMap { pid_t($0) }
        #endif
        gaze = Gaze(only: only)
    }

    func start() {
        let hear: @Sendable ([Sight], Bool) -> Void = { [weak self] all, isPrivate in Task { @MainActor in self?.heard(all, isPrivate) } }
        gaze.hear = hear
        monitors = [NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .leftMouseUp]) { [weak self] e in
            MainActor.assumeIsolated {
                guard let self, Eyes.counts(e), let p = e.cgEvent?.location else { return }
                switch e.type {
                case .leftMouseUp:
                    // Far from where it went down? Then you dragged something, or let go of a menu.
                    guard let d = self.down, hypot(p.x - d.at.x, p.y - d.at.y) > 14 else { return }
                    self.gaze.letGo(at: p, in: Eyes.owner(at: p), self.time)
                default:
                    self.down = (p, self.time)
                    self.gaze.click(at: p, in: Eyes.owner(at: p), count: e.clickCount, isRight: e.type == .rightMouseDown, self.time)
                }
            }
        }, NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
            MainActor.assumeIsolated {
                // Only shortcuts and return. Everything else isn't even looked at.
                let flags = e.modifierFlags.intersection([.command, .control, .option, .shift]), isReturn = e.keyCode == 36 || e.keyCode == 76
                guard flags.contains(.command) || flags.contains(.control) || isReturn, !e.isARepeat, Eyes.counts(e), let self else { return }
                let key = isReturn ? "return" : e.keyCode == 48 ? "tab" : e.keyCode == 49 ? "space" : e.keyCode == 53 ? "esc" : [51, 117].contains(e.keyCode) ? "delete" : (e.charactersIgnoringModifiers ?? "").lowercased()
                guard key.unicodeScalars.first.map({ $0.value > 32 && $0.value < 0xF700 }) ?? false else { return }
                let marks = [(NSEvent.ModifierFlags.control, "ctrl"), (.option, "alt"), (.shift, "shift"), (.command, "cmd")].filter { flags.contains($0.0) }.map(\.1)
                self.gaze.press((marks + [key]).joined(separator: "+"), self.time)
            }
        }].compactMap { $0 }
        // Four times a second: which app, which page, and what's in the box you're in.
        let clock = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self.map { $0.look($0.time) } } }
        RunLoop.main.add(clock, forMode: .common)
        self.clock = clock
        look(0)
    }

    private func look(_ time: Double) {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        let m = NSEvent.mouseLocation, high = NSScreen.screens.first?.frame.height ?? 0
        let p = CGPoint(x: m.x, y: high - m.y)
        gaze.look(.init(app), pointer: p, over: Eyes.owner(at: p), time)
    }

    /// The app that would get a click here. Nil if that's the frog, or Phota itself: that isn't what you're showing, and macOS
    /// only lets the main thread look inside its own windows. Asking for it anywhere else is a crash.
    static func owner(at p: CGPoint) -> pid_t? {
        let mine = ProcessInfo.processInfo.processIdentifier, high = NSScreen.screens.first?.frame.height ?? 0
        let n = NSWindow.windowNumber(at: CGPoint(x: p.x, y: high - p.y), belowWindowWithWindowNumber: 0)
        guard n > 0, let w = (CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(n)) as? [[String: Any]])?.first, var pid = w[kCGWindowOwnerPID as String] as? pid_t else { return nil }
        // The menu bar is a window of macOS, but what's in it belongs to the app in front.
        if w[kCGWindowOwnerName as String] as? String == "Window Server" { pid = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? mine }
        return pid == mine ? nil : pid
    }

    private static func counts(_ e: NSEvent) -> Bool {
        #if DEBUG
        // A test only sees what the test does, and never what you do.
        if UserDefaults.standard.string(forKey: "home") != nil { return e.cgEvent?.getIntegerValueField(.eventSourceUserData) == 4242 }
        #endif
        return true
    }

    private func heard(_ all: [Sight], _ isPrivate: Bool) {
        if isPrivate != self.isPrivate { self.isPrivate = isPrivate; onPrivate(isPrivate) }
        for s in all { onSight(s) }
    }

    func stop() async {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors = []
        clock?.invalidate(); clock = nil
        let last = await gaze.finish()
        heard(last, false)
        gaze.hear = { _, _ in }
    }
}

/// The part that looks at the names of things. An app can take a while to answer, so it does that on a line of its own.
nonisolated final class Gaze: @unchecked Sendable {
    struct App: Sendable {
        var pid: pid_t, name: String, bundle: String
        @MainActor init(_ a: NSRunningApplication) { pid = a.processIdentifier; name = a.localizedName ?? "an app"; bundle = a.bundleIdentifier ?? "" }
        init(pid: pid_t, name: String, bundle: String) { self.pid = pid; self.name = name; self.bundle = bundle }
        var isPrivate: Bool { HandRules.isVault(bundle) || HandRules.isConsole(bundle) }
        var isBrowser: Bool { HandRules.isBrowser(bundle) }
    }

    private let line = DispatchQueue(label: "app.phota.eyes", qos: .userInitiated)
    private let only: pid_t?
    // Everything below lives on the line.
    private var speak: @Sendable ([Sight], Bool) -> Void = { _, _ in }
    var hear: @Sendable ([Sight], Bool) -> Void { get { line.sync { speak } } set { line.sync { speak = newValue } } }
    private var app: App?, window = "", page = ""
    private var elements: [pid_t: AXUIElement] = [:], woken: [pid_t] = [], isBusy = false
    /// The box you're typing in: what was in it, what's in it now, and since when that hasn't changed.
    private struct Box { var element: AXUIElement, name: String, role: String, frame: CGRect?, app: String, window: String, page: String, before: String, now: String, changed: Double, isPage: Bool }
    private var box: Box?
    /// A menu button you opened, and what it said before that.
    private var open: (element: AXUIElement, name: String, app: String, window: String, page: String, frame: CGRect?, before: String, since: Double, isLast: Bool)?
    private var isHidden = false
    /// What the pointer was on just before you clicked, for things that are gone right after.
    private var under: (thing: Thing, at: CGPoint, time: Double)?, held: (thing: Thing, at: CGPoint)?, last = CGPoint(x: -1, y: -1)

    init(only: pid_t?) { self.only = only }

    // MARK: What it does

    func look(_ front: App, pointer: CGPoint, over pid: pid_t?, _ time: Double) {
        guard only == nil || front.pid == only else { return }
        line.async { [self] in
            // It's still waiting for an answer to the last one.
            guard !isBusy else { return }
            isBusy = true
            defer { isBusy = false }
            var out: [Sight] = []
            turn(to: front, time, &out)
            pick(time, &out)
            read(front, time, &out)
            if !isHidden, hypot(pointer.x - last.x, pointer.y - last.y) > 3 { last = pointer; if let t = thing(at: pointer, in: pid) { under = (t, pointer, time) } }
            speak(out, isHidden)
        }
    }

    func click(at p: CGPoint, in pid: pid_t?, count: Int, isRight: Bool, _ time: Double) {
        line.async { [self] in
            var out: [Sight] = []
            let found = thing(at: p, in: pid)
            // A click in another app comes before that app is in front.
            if let f = found, f.app.pid != app?.pid { leave(time, &out); turn(to: f.app, time - 0.01, &out) }
            pick(time - 0.03, &out)
            leave(time - 0.02, &out)
            held = nil
            guard !isHidden || !(app?.isPrivate ?? false) else { out.append(secret(time, p)); return speak(out, isHidden) }
            var t = found
            // It was a menu, and that closed already. Or something that went away.
            if t == nil || t!.name.isEmpty || t!.isWindow, let u = under, time - u.time < 1.5, hypot(u.at.x - p.x, u.at.y - p.y) < 8, !u.thing.name.isEmpty { t = u.thing }
            guard let t, only == nil || t.app.pid == only else { return speak(out, isHidden) }
            held = (t, p); open?.isLast = false
            // Opening a menu says nothing yet. What you choose in it does, with the mouse or with the keyboard.
            if t.role == "AXPopUpButton", let e = t.element { watch(e, t.name, t.app.name, t.window, t.frame, t.value, time) }
            if t.role == "AXMenuItem", let b = t.button, let f = Gaze.frame(b), f.contains(p) {
                if open == nil { watch(b, t.parent, t.app.name, Gaze.part(b, kAXWindowAttribute).flatMap { Gaze.text($0, kAXTitleAttribute) } ?? window, f, Gaze.value(b), time) }
                return speak(out, isHidden)
            }
            // The Dock only opens an app, and that shows by itself.
            if t.role == "AXDockItem" || t.app.bundle == "com.apple.dock" { return speak(out, isHidden) }
            if t.isSecret || HandRules.isCode(t.name) { out.append(secret(time, p, t.name)); return speak(out, isHidden) }
            var s = Sight(kind: isRight ? .right : count == 2 ? .double : .click, app: t.app.name, window: t.window, page: page, role: t.role, name: t.name, at: t.frame.map { CGPoint(x: clamp(p.x, $0.minX, $0.maxX), y: clamp(p.y, $0.minY, $0.maxY)) } ?? p, time: time)
            if s.kind == .click {
                if ["AXMenuItem"].contains(t.role) { s.kind = .choose; s.value = t.parent; open = nil }
                // It turns when you let go, so now it still is what it was.
                if ["AXCheckBox", "AXSwitch"].contains(t.role) { s.kind = .turn; s.value = t.value == "1" ? "off" : "on" }
            }
            if count <= 2 { out.append(s) }
            speak(out, isHidden)
        }
    }

    /// You let go somewhere else.
    func letGo(at p: CGPoint, in pid: pid_t?, _ time: Double) {
        line.async { [self] in
            guard let h = held, !isHidden else { return }
            held = nil
            let t = thing(at: p, in: pid) ?? under.flatMap { time - $0.time < 0.6 ? $0.thing : nil }
            guard let t, only == nil || t.app.pid == only else { return }
            var s = Sight(kind: .drag, app: t.app.name, window: t.window, page: page, role: h.thing.role, name: h.thing.name, value: t.name, at: p, time: time)
            if t.role == "AXMenuItem" { open = nil; s.kind = .choose; s.role = t.role; s.name = t.name; s.value = h.thing.name } else if ["AXTextField", "AXTextArea", "AXStaticText", "AXWindow", "AXScrollBar", "AXSplitter", "AXWebArea", "AXSlider", "AXScrollArea", "AXToolbar"].contains(h.thing.role) || h.thing.name.isEmpty || h.thing.name == t.name { return }
            speak([s], isHidden)
        }
    }

    func press(_ keys: String, _ time: Double) {
        line.async { [self] in
            var out: [Sight] = []
            guard let app, !app.isPrivate else { return }
            // Things you do in a box while writing don't matter, only what's in it in the end.
            let isEditing = ["cmd+a", "cmd+z", "shift+cmd+z", "cmd+delete", "alt+delete", "ctrl+a", "ctrl+e", "ctrl+k"].contains(keys)
            if isEditing || isHidden { return }
            if keys == "cmd+tab" || keys == "cmd+space" || keys == "shift+cmd+tab" { return }
            // Return in an open menu chooses something, and that shows in a moment.
            if keys == "return", let o = open, o.isLast, time - o.since < 10 { return }
            let element = focused(app)
            if keys == "cmd+c" || keys == "cmd+x" {
                let what = element.flatMap { Gaze.text($0, kAXSelectedTextAttribute) } ?? ""
                out.append(Sight(kind: .copy, app: app.name, window: window, page: page, value: String(Redact.clean(what).prefix(160)), time: time))
            } else {
                let b = box
                // Return in a long text is a new line.
                if keys == "return", b?.role == "AXTextArea", !(b?.isPage ?? false) { return }
                leave(time - 0.02, &out, keepsBox: keys == "cmd+v")
                if keys != "cmd+v" { out.append(Sight(kind: .key, app: app.name, window: window, page: page, role: b?.role ?? "", name: b?.name ?? "", value: keys, time: time)) }
            }
            speak(out, isHidden)
        }
    }

    func finish() async -> [Sight] {
        await withCheckedContinuation { c in
            line.async { [self] in
                var out: [Sight] = []
                pick(.greatestFiniteMagnitude, &out)
                if let app { read(app, box?.changed ?? 0, &out) }
                leave(box?.changed ?? 0, &out)
                for pid in woken { if let e = elements[pid] { AXUIElementSetAttributeValue(e, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) } }
                woken = []; elements = [:]; app = nil; box = nil; open = nil
                c.resume(returning: out)
            }
        }
    }

    // MARK: Looking

    private func watch(_ e: AXUIElement, _ name: String, _ app: String, _ window: String, _ frame: CGRect?, _ before: String, _ time: Double) {
        if let o = open, CFEqual(o.element, e) { open!.since = time; open!.isLast = true; return }
        open = (e, name, app, window, page, frame, before, time, true)
    }

    /// Does the menu button say something else now? Then you chose that.
    private func pick(_ time: Double, _ out: inout [Sight]) {
        guard let o = open else { return }
        let now = Gaze.value(o.element)
        guard !now.isEmpty, now != o.before else { if time - o.since > 20 { open = nil }; return }
        open = nil
        out.append(Sight(kind: .choose, app: o.app, window: o.window, page: o.page, role: "AXPopUpButton", name: String(now.prefix(90)), value: o.name, at: o.frame.map { CGPoint(x: $0.midX, y: $0.midY) }, time: time))
    }

    private func secret(_ time: Double, _ p: CGPoint?, _ name: String = "") -> Sight { Sight(kind: .secret, app: app?.name ?? "this app", window: "", page: "", name: name, at: p, time: time) }

    private func turn(to next: App, _ time: Double, _ out: inout [Sight]) {
        guard next.pid != app?.pid else { return }
        // These come and go by themselves.
        guard !["com.apple.dock", "com.apple.controlcenter", "com.apple.notificationcenterui", "com.apple.spotlight", "com.apple.windowmanager", "com.apple.loginwindow"].contains(next.bundle.lowercased()) else { return }
        leave(time, &out)
        app = next; window = ""; page = ""
        wake(next)
        out.append(Sight(kind: .app, app: next.name, time: time))
        if next.isPrivate { isHidden = true; out.append(secret(time + 0.001, nil)) } else { isHidden = false }
    }

    /// Browsers and apps that are made of web pages only say what's on them if you ask for it.
    private func wake(_ a: App) {
        let e = element(a.pid)
        if a.isBrowser {
            var v: CFTypeRef?
            let isOn = AXUIElementCopyAttributeValue(e, "AXEnhancedUserInterface" as CFString, &v) == .success && (v as? Bool) == true
            if !isOn, !a.bundle.lowercased().hasPrefix("com.apple."), AXUIElementSetAttributeValue(e, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) == .success { woken.append(a.pid) }
        } else { AXUIElementSetAttributeValue(e, "AXManualAccessibility" as CFString, kCFBooleanTrue) }
    }

    private func element(_ pid: pid_t) -> AXUIElement {
        if let e = elements[pid] { return e }
        let e = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(e, 0.5)
        elements[pid] = e
        return e
    }

    private func focused(_ a: App) -> AXUIElement? { Gaze.part(element(a.pid), kAXFocusedUIElementAttribute) }

    /// Which window and page it is, and what's in the box.
    private func read(_ a: App, _ time: Double, _ out: inout [Sight]) {
        guard a.pid == app?.pid, !a.isPrivate else { return }
        let w = Gaze.part(element(a.pid), kAXFocusedWindowAttribute)
        window = w.flatMap { Gaze.text($0, kAXTitleAttribute) } ?? window
        let focus = focused(a)
        if a.isBrowser {
            let link = Sight.clean(w.flatMap { Gaze.text($0, kAXDocumentAttribute) } ?? focus.flatMap(Gaze.page) ?? "")
            if !link.isEmpty, link != page { page = link; out.append(Sight(kind: .page, app: a.name, window: window, page: link, time: time)) }
        }
        guard let focus else { return }
        let role = Gaze.text(focus, kAXRoleAttribute) ?? "", isBox = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(role)
        let isSecret = isBox && (Gaze.text(focus, kAXSubroleAttribute) == kAXSecureTextFieldSubrole || HandRules.isCode(Gaze.name(focus)))
        if isSecret {
            if !isHidden { leave(time, &out); isHidden = true; out.append(secret(time, Gaze.frame(focus).map { CGPoint(x: $0.midX, y: $0.midY) }, Gaze.name(focus))) }
            return
        }
        isHidden = false
        if let b = box, CFEqual(b.element, focus) {
            let v = Gaze.text(focus, kAXValueAttribute) ?? b.now
            if v != b.now { box!.now = v; box!.changed = time }
            return
        }
        leave(time, &out)
        guard isBox else { return }
        let v = Gaze.text(focus, kAXValueAttribute) ?? "", isPage = Gaze.page(focus) != nil
        // The bar with the address in it: the page itself says enough.
        if a.isBrowser, !isPage { return }
        box = Box(element: focus, name: Gaze.name(focus), role: Gaze.text(focus, kAXSubroleAttribute) == "AXSearchField" ? "AXSearchField" : role, frame: Gaze.frame(focus), app: a.name, window: window, page: page, before: v, now: v, changed: time, isPage: isPage)
    }

    /// You're done with a box. What did you put in it?
    private func leave(_ time: Double, _ out: inout [Sight], keepsBox: Bool = false) {
        guard var b = box else { return }
        if let v = Gaze.text(b.element, kAXValueAttribute), v != b.now, !v.isEmpty { b.now = v; b.changed = time }
        if keepsBox { box = b; return }
        box = nil
        guard b.now != b.before, !b.now.isEmpty else { return }
        let new = b.before.count > 200 || b.role == "AXTextArea" ? Gaze.added(b.before, b.now) : b.now
        let value = Redact.clean(new).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        out.append(Sight(kind: .fill, app: b.app, window: b.window, page: b.page, role: b.role, name: b.name, value: String(value.prefix(1500)), at: b.frame.map { CGPoint(x: $0.minX + min(40, $0.width / 2), y: $0.midY) }, time: min(time, b.changed + 0.01)))
    }

    /// The part of a long text that's new.
    static func added(_ old: String, _ new: String) -> String {
        guard !old.isEmpty else { return new }
        let a = Array(old), b = Array(new)
        var from = 0, end = 0
        while from < a.count, from < b.count, a[from] == b[from] { from += 1 }
        while end < a.count - from, end < b.count - from, a[a.count - 1 - end] == b[b.count - 1 - end] { end += 1 }
        return String(b[from..<(b.count - end)])
    }

    // MARK: Things

    struct Thing { var app: App, role: String, name: String, value = "", parent = "", window = "", frame: CGRect?, isSecret = false, isWindow = false, element: AXUIElement?, button: AXUIElement? }

    private static let live: Set<String> = ["AXButton", "AXLink", "AXCheckBox", "AXSwitch", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXMenuItem", "AXMenuBarItem", "AXTextField", "AXTextArea", "AXComboBox", "AXSearchField", "AXDisclosureTriangle", "AXDockItem", "AXSlider", "AXIncrementor", "AXTabButton", "AXColorWell"]
    private static let rows: Set<String> = ["AXRow", "AXCell", "AXOutlineRow", "AXListItem"]

    /// The button or the box at a point, and not the letters that happen to be on it.
    private func thing(at p: CGPoint, in target: pid_t?) -> Thing? {
        // Only ever that one app, and never "whatever is there": that could be the frog itself.
        guard let target, target != ProcessInfo.processInfo.processIdentifier, only == nil || target == only else { return nil }
        var found: AXUIElement?
        guard AXUIElementCopyElementAtPosition(element(target), Float(p.x), Float(p.y), &found) == .success, let hit = found else { return nil }
        var pid: pid_t = 0
        AXUIElementGetPid(hit, &pid)
        guard pid != ProcessInfo.processInfo.processIdentifier, only == nil || pid == only else { return nil }
        let running = NSRunningApplication(processIdentifier: pid)
        let owner = app?.pid == pid ? app! : App(pid: pid, name: running?.localizedName ?? "an app", bundle: running?.bundleIdentifier ?? "")
        var best: AXUIElement?, row: AXUIElement?, named: AXUIElement?, e: AXUIElement? = hit
        for _ in 0..<7 {
            guard let now = e else { break }
            let role = Gaze.text(now, kAXRoleAttribute) ?? ""
            if ["AXWindow", "AXApplication", "AXWebArea", "AXSheet"].contains(role) { break }
            if Gaze.live.contains(role) { best = now; break }
            if row == nil, Gaze.rows.contains(role) { row = now }
            if named == nil, !Gaze.own(now).isEmpty { named = now }
            e = Gaze.part(now, kAXParentAttribute)
        }
        let pick = best ?? row ?? named ?? hit, role = Gaze.text(pick, kAXRoleAttribute) ?? "", sub = Gaze.text(pick, kAXSubroleAttribute) ?? ""
        let window = Gaze.part(pick, kAXWindowAttribute).flatMap { Gaze.text($0, kAXTitleAttribute) } ?? ""
        return Thing(app: owner, role: sub == "AXTabButton" ? "AXTabButton" : sub == "AXSwitch" ? "AXSwitch" : sub == "AXSearchField" ? "AXSearchField" : Gaze.rows.contains(role) ? "AXRow" : role, name: Gaze.name(pick), value: Gaze.value(pick), parent: role == "AXMenuItem" ? Gaze.menu(of: pick) : "", window: window, frame: Gaze.frame(pick), isSecret: sub == kAXSecureTextFieldSubrole, isWindow: ["AXWindow", "AXApplication", "AXWebArea", "AXSheet", "AXGroup", "AXScrollArea", "AXSplitGroup"].contains(role), element: pick, button: role == "AXMenuItem" ? Gaze.button(of: pick) : nil)
    }

    static func text(_ e: AXUIElement, _ name: String) -> String? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success, let v else { return nil }
        return v as? String ?? (v as? URL)?.absoluteString ?? (CFGetTypeID(v) == CFURLGetTypeID() ? (v as! CFURL as URL).absoluteString : nil)
    }
    private static func value(_ e: AXUIElement) -> String {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, kAXValueAttribute as CFString, &v) == .success, let v else { return "" }
        return v as? String ?? (v as? NSNumber)?.stringValue ?? ""
    }
    static func part(_ e: AXUIElement, _ name: String) -> AXUIElement? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success, let v, CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }
    static func frame(_ e: AXUIElement) -> CGRect? {
        var p: CFTypeRef?, s: CFTypeRef?, at = CGPoint.zero, size = CGSize.zero
        guard AXUIElementCopyAttributeValue(e, kAXPositionAttribute as CFString, &p) == .success, AXUIElementCopyAttributeValue(e, kAXSizeAttribute as CFString, &s) == .success, let p, let s else { return nil }
        guard AXValueGetValue(p as! AXValue, .cgPoint, &at), AXValueGetValue(s as! AXValue, .cgSize, &size), size.width > 1, size.height > 1 else { return nil }
        return CGRect(origin: at, size: size)
    }

    /// What it's called by itself.
    private static func own(_ e: AXUIElement) -> String {
        for k in [kAXTitleAttribute, kAXDescriptionAttribute] { if let t = text(e, k).map(tidy), !t.isEmpty { return t } }
        if ["AXStaticText"].contains(text(e, kAXRoleAttribute) ?? "") { return tidy(value(e)) }
        return ""
    }
    private static func tidy(_ s: String) -> String { String(s.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(90)) }

    /// Its own name, or else that of its label, or else the first words that are on it.
    static func name(_ e: AXUIElement) -> String {
        let mine = own(e)
        if !mine.isEmpty { return mine }
        if let l = part(e, kAXTitleUIElementAttribute) { let t = own(l); if !t.isEmpty { return t } }
        let role = text(e, kAXRoleAttribute) ?? ""
        if ["AXTextField", "AXTextArea", "AXComboBox"].contains(role) { return text(e, kAXPlaceholderValueAttribute).map(tidy) ?? text(e, kAXHelpAttribute).map(tidy) ?? "" }
        // A row in a list, or a link around a picture.
        var line = [e], many = 0
        while let next = line.first, many < 30 {
            line.removeFirst(); many += 1
            if many > 1 {
                let r = text(next, kAXRoleAttribute) ?? "", t = r == "AXTextField" ? tidy(value(next)) : own(next)
                if !t.isEmpty { return t }
            }
            var v: CFTypeRef?
            if AXUIElementCopyAttributeValue(next, kAXChildrenAttribute as CFString, &v) == .success, let all = v as? [AXUIElement] { line += all.prefix(8) }
        }
        return text(e, kAXHelpAttribute).map(tidy) ?? ""
    }

    /// The page something is on. Nil if it isn't on a page.
    static func page(_ e: AXUIElement) -> String? {
        var now: AXUIElement? = e
        for _ in 0..<40 {
            guard let n = now else { return nil }
            if text(n, kAXRoleAttribute) == "AXWebArea" { return text(n, kAXURLAttribute) ?? "" }
            now = part(n, kAXParentAttribute)
        }
        return nil
    }

    /// The menu button it came out of.
    private static func button(of e: AXUIElement) -> AXUIElement? {
        var now = part(e, kAXParentAttribute)
        for _ in 0..<3 {
            guard let n = now else { return nil }
            if text(n, kAXRoleAttribute) == "AXPopUpButton" { return n }
            now = part(n, kAXParentAttribute)
        }
        return nil
    }

    /// The menu it's in: "File".
    private static func menu(of e: AXUIElement) -> String {
        var now = part(e, kAXParentAttribute), names: [String] = []
        for _ in 0..<6 {
            guard let n = now else { break }
            let r = text(n, kAXRoleAttribute) ?? ""
            if ["AXMenuItem", "AXMenuBarItem", "AXPopUpButton", "AXMenuButton"].contains(r) { let t = name(n); if !t.isEmpty { names.insert(t, at: 0) }; if r != "AXMenuItem" { break } }
            now = part(n, kAXParentAttribute)
        }
        return names.joined(separator: " > ")
    }
}
