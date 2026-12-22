import AppKit
import ApplicationServices

/// Takes the place of Nassimdive's own overlay. It draws nothing itself. Before every click and every key it tells Phota
/// what's about to happen, and it waits until Phota says go. Phota's frog hops there, shows it to you, and asks you first
/// if it's something that can't be undone.
enum Overlay {
    /// The app that draws, and the line to it.
    static let phota = pid_t(ProcessInfo.processInfo.environment["PHOTA_PID"] ?? "") ?? 0
    private static var line: Int32 = -1
    private static let writing = NSLock(), waiting = NSCondition()
    private static var answers: [Int: String?] = [:], count = 0
    /// The sign with the stop button. The frog's own clicks stay away from it.
    private static var signs: [CGRect] = []
    /// Windows it may look at.
    private static var known: Set<Int> = []
    private static var op = "", looked = 0.0

    // MARK: The line

    static func show() {
        let path = ProcessInfo.processInfo.environment["PHOTA_HANDS"] ?? ""
        line = socket(AF_UNIX, SOCK_STREAM, 0)
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        let room = MemoryLayout.size(ofValue: a.sun_path)
        guard phota > 0, !path.isEmpty, path.utf8.count < room, line >= 0 else { return fail() }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let isThere = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(line, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } } == 0
        guard isThere else { return fail() }
        tell(["is": "here"])
        Thread { listen() }.start()
    }

    private static func fail() {
        Session.send(["stopped": "closed", "error": "Phota isn't there."])
        exit(2)
    }

    private static func tell(_ m: Map) {
        guard line >= 0, var data = try? JSONSerialization.data(withJSONObject: m) else { return }
        data.append(10)
        writing.lock(); defer { writing.unlock() }
        data.withUnsafeBytes { p in
            var off = 0
            while off < p.count {
                let n = write(line, p.baseAddress! + off, p.count - off)
                if n < 0, errno == EINTR { continue }
                if n <= 0 { return }
                off += n
            }
        }
    }

    private static func listen() {
        var rest = Data(), part = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(line, &part, part.count)
            if n < 0, errno == EINTR { continue }
            // Without Phota there's nobody to show it, and no stop button.
            if n <= 0 { return Session.stop("disconnected") }
            rest.append(contentsOf: part[0..<n])
            while let end = rest.firstIndex(of: 10) {
                let one = rest[rest.startIndex..<end]
                rest = Data(rest[(end + 1)...])
                guard let m = try? JSONSerialization.jsonObject(with: one) as? Map else { continue }
                if m.flag("stop") { Session.stop("button") }
                if let s = m["sign"] as? [Double] {
                    waiting.lock(); signs = s.count == 4 ? [CGRect(x: s[0], y: s[1], width: s[2], height: s[3])] : []; waiting.unlock()
                }
                if let id = m["n"] as? Int { waiting.lock(); answers[id] = .some(m["no"] as? String); waiting.broadcast(); waiting.unlock() }
            }
        }
    }

    /// Waits for Phota's go. No answer is a no.
    private static func ask(_ m: Map) throws {
        try Session.check()
        waiting.lock(); count += 1; let id = count; waiting.unlock()
        var m = m
        m["is"] = "may"; m["n"] = id
        tell(m)
        let end = nowMs() + 9000
        waiting.lock()
        while answers[id] == nil, Session.reason == nil, nowMs() < end { waiting.wait(until: Date(timeIntervalSinceNow: 0.03)) }
        let answer = answers.removeValue(forKey: id)
        waiting.unlock()
        try Session.check()
        guard let answer else { throw Failure("Phota didn't answer, so nothing was sent.") }
        if let no = answer { throw Failure(no) }
    }

    // MARK: What's about to happen

    private static func about(_ w: Win?) -> Map {
        guard let w else { return [:] }
        let app = NSRunningApplication(processIdentifier: w.pid)
        return ["app": app?.bundleIdentifier ?? "", "called": app?.localizedName ?? "", "title": Apps.title(w), "window": w.id]
    }
    private static func numbers(_ r: CGRect) -> [Double] { [r.minX, r.minY, r.width, r.height].map { Double($0) } }

    /// Whatever has the keyboard right now.
    private static func focus(_ w: Win) -> Map {
        guard let e = AX.element(w.app, kAXFocusedUIElementAttribute), let n = Node(e) else { return [:] }
        var m: Map = ["role": n.type ?? n.role, "name": n.ownName.isEmpty ? n.placeholder : n.ownName, "secret": n.secure, "many": n.role == "AXTextArea", "empty": (n.valueText ?? "").isEmpty]
        if let t = n.titleElement.flatMap({ Node($0) }), n.ownName.isEmpty { m["name"] = t.ownName.isEmpty ? t.valueText ?? "" : t.ownName }
        if let f = n.frame { m["box"] = numbers(f) }
        return m
    }

    /// What a click at this point would press.
    private static func below(_ p: CGPoint, _ w: Win?) -> Map {
        var hit: AXUIElement?
        guard let w, AXUIElementCopyElementAtPosition(w.app, Float(p.x), Float(p.y), &hit) == .success else { return [:] }
        var e = hit, words = "", m: Map = [:]
        for _ in 0..<6 {
            guard let x = e, let n = Node(x) else { break }
            if words.isEmpty { words = n.ownName }
            if let t = n.type, ["Button", "Hyperlink", "MenuItem", "CheckBox", "RadioButton", "TabItem", "ComboBox", "Edit", "ListItem", "TreeItem"].contains(t) {
                m = ["role": t, "name": n.ownName.isEmpty ? words : n.ownName, "secret": n.secure]
                if let f = n.frame { m["box"] = numbers(f) }
                return m
            }
            e = AX.element(x, kAXParentAttribute)
        }
        return ["role": "", "name": words]
    }

    /// Before every step. Reading asks once for every window, and everything that changes something asks every time.
    static func begin(_ op: String, _ a: Map) throws {
        self.op = op
        let w = a.has("window") ? try? Apps.window(a) : nil
        var m = about(w)
        m["op"] = op
        switch op {
        case "ui", "state", "settle", "until", "value", "pageText", "remember", "shot", "see", "watch", "ocr", "findVisual", "focus", "wait", "windows":
            if let w, !known.contains(w.id) { m["op"] = "look"; try ask(m); known.insert(w.id) }
            if nowMs() - looked > 250 { looked = nowMs(); tell(["is": "looks", "op": op]) }
        case "click", "move":
            // With a control, the frog hears about it once it's found.
            guard !a.has("control") else { return }
            let p = try Capture.translate(a, "x", "y", w)
            below(p, w).forEach { m[$0.key] = $0.value }
            m["at"] = [Double(p.x), Double(p.y)]
            if a.str("button", "left") != "left" { m["button"] = a.str("button", "left") }
            try ask(m)
        case "drag":
            let p = try Capture.translate(a, "x", "y", w), q = try Capture.translate(a, "toX", "toY", w)
            below(p, w).forEach { m[$0.key] = $0.value }
            m["at"] = [Double(p.x), Double(p.y)]; m["to"] = [Double(q.x), Double(q.y)]
            try ask(m)
        case "key", "text", "pasteText":
            guard !a.has("control") || op == "key" else { return }
            if let w { focus(w).forEach { m[$0.key] = $0.value } }
            if op == "key" { m["keys"] = a.str("keys", "") }
            try ask(m)
        case "filePick": m["path"] = a.str("path", ""); try ask(m)
        case "launch": m["name"] = a.str("app", ""); try ask(m)
        case "reflex", "moveRel", "place": try ask(m)
        case "scroll": tell(["is": "looks", "op": "scroll"])
            if let w, !known.contains(w.id) { m["op"] = "look"; try ask(m); known.insert(w.id) }
        case "setValue", "selectItem", "activate", "scrollIntoView": break
        default: try ask(m)
        }
    }

    /// The control that a step is about, right before it's used.
    static func target(_ item: Observed, _ n: Node, _ a: Map, _ w: Win) throws {
        // It already asked, with the key itself.
        if op == "key" { return }
        var m = about(w)
        m["op"] = op; m["role"] = item.type; m["name"] = item.name; m["secret"] = n.secure; m["many"] = n.role == "AXTextArea"
        if let f = n.frame { m["box"] = numbers(f.intersection(item.clip).isNull ? f : f.intersection(item.clip)) }
        if a.has("option") { m["option"] = a.str("option", "") }
        if a.str("button", "left") != "left" { m["button"] = a.str("button", "left") }
        if a.flag("background") { m["background"] = true }
        try ask(m)
    }

    static func moved(_ p: CGPoint) {}
    static func clicked(_ p: CGPoint) { tell(["is": "hit", "at": [Double(p.x), Double(p.y)]]) }

    static func isStop(_ p: CGPoint) -> Bool { waiting.lock(); defer { waiting.unlock() }; return signs.contains { $0.contains(p) } }
    static var bounds: [CGRect] { NSScreen.screens.map { _ in .zero } }

    static func hide(_ reason: String?, then done: @escaping () -> Void) {
        tell(["is": "bye", "why": reason ?? "closed"])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: done)
    }

    // MARK: Esc

    /// Esc from a real keyboard ends it, in any app. The frog's own Esc does not.
    private static var tap: CFMachPort?
    static func watchEscape() -> Bool {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask, callback: { _, type, e, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { if let t = Overlay.tap { CGEvent.tapEnable(tap: t, enable: true) } }
            else if type == .keyDown, e.getIntegerValueField(.keyboardEventKeycode) == 53, e.getIntegerValueField(.eventSourceUserData) != Session.marker { Session.stop("escape") }
            return Unmanaged.passUnretained(e)
        }, userInfo: nil) else { return false }
        tap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }
}
