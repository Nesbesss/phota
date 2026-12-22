import AppKit
import ApplicationServices

struct Win {
    let id: Int
    let pid: pid_t
    let el: AXUIElement
    let app: AXUIElement
    let web: Bool
}

enum Apps {
    private static var elements: [pid_t: AXUIElement] = [:]
    private static var enabledByUs: [pid_t] = []
    private static let chromium: Set<String> = ["com.google.Chrome", "com.google.Chrome.canary", "com.google.Chrome.beta", "com.google.Chrome.dev", "com.google.chrome.for.testing", "org.chromium.Chromium",
        "com.microsoft.edgemac", "com.brave.Browser", "com.vivaldi.Vivaldi", "com.operasoftware.Opera", "company.thebrowser.Browser", "company.thebrowser.dia"]
    private(set) static var browsers: Set<pid_t> = []
    static var fresh: [pid_t: Double] = [:]

    static func element(_ pid: pid_t) -> AXUIElement {
        if let e = elements[pid] { return e }
        let e = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(e, 1.5)
        elements[pid] = e
        // Chromium and Electron build their accessibility tree only on request.
        let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
        if chromium.contains(bundle) {
            browsers.insert(pid)
            if AX.bool(e, "AXEnhancedUserInterface") != true,
               AXUIElementSetAttributeValue(e, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) == .success {
                enabledByUs.append(pid)
                fresh[pid] = nowMs()
            }
        } else if AXUIElementSetAttributeValue(e, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success {
            fresh[pid] = nowMs()
        }
        Dirty.observe(pid, e)
        return e
    }

    static func restoreAccessibility() {
        for pid in enabledByUs {
            if let e = elements[pid] { AXUIElementSetAttributeValue(e, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse) }
        }
        enabledByUs = []
    }

    struct Info { let id: Int; let pid: pid_t; let title: String; let owner: String; let bounds: CGRect; let layer: Int; let alpha: Double }
    static func onscreen(all: Bool = false) -> [Info] {
        let opts: CGWindowListOption = all ? [.optionAll] : [.optionOnScreenOnly, .excludeDesktopElements]
        let raw = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [Map] ?? []
        return raw.compactMap { w in
            guard let id = w[kCGWindowNumber as String] as? Int, let pid = w[kCGWindowOwnerPID as String] as? Int,
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b) else { return nil }
            return Info(id: id, pid: pid_t(pid), title: w[kCGWindowName as String] as? String ?? "",
                        owner: w[kCGWindowOwnerName as String] as? String ?? "", bounds: r,
                        layer: w[kCGWindowLayer as String] as? Int ?? 0, alpha: w[kCGWindowAlpha as String] as? Double ?? 1)
        }
    }

    static func front() -> pid_t { NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0 }

    /// The focused window of the frontmost app. A sheet counts as its own window.
    static func foreground() -> Int {
        let pid = front()
        return pid == 0 ? 0 : focused(pid)?.id ?? 0
    }
    static func focused(_ pid: pid_t) -> (id: Int, el: AXUIElement)? {
        let app = element(pid)
        guard let w = AX.element(app, kAXFocusedWindowAttribute) ?? AX.element(app, kAXMainWindowAttribute), let id = AX.windowID(w) else { return nil }
        return (id, w)
    }

    private static var cache: [Int: Win] = [:]
    static func window(_ id: Int) throws -> Win {
        if let w = cache[id] {
            if AX.string(w.el, kAXRoleAttribute) != nil { return w }
            cache[id] = nil
        }
        guard let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(id)) as? [Map])?.first,
              let pid = info[kCGWindowOwnerPID as String] as? Int else { throw Failure("Window unavailable. Refresh windows.") }
        let app = element(pid_t(pid))
        var candidates = AX.elements(app, kAXWindowsAttribute)
        if let f = AX.element(app, kAXFocusedWindowAttribute) { candidates.append(f) }
        for pass in 0..<2 {
            for w in candidates where AX.windowID(w) == id {
                let win = Win(id: id, pid: pid_t(pid), el: w, app: app, web: browsers.contains(pid_t(pid)))
                cache[id] = win
                return win
            }
            if pass == 0 { candidates = candidates.flatMap { w in AX.elements(w, kAXChildrenAttribute).filter { AX.string($0, kAXRoleAttribute) == "AXSheet" } } }
        }
        throw Failure("Window unavailable. Refresh windows.")
    }
    static func window(_ a: Map) throws -> Win {
        let w = try window(a.num("window"))
        if a.has("pid"), try a.num("pid") != Int(w.pid) { throw Failure("Window unavailable. It belongs to another process.") }
        return w
    }

    static func title(_ w: Win) -> String { AX.string(w.el, kAXTitleAttribute) ?? "" }
    static func bounds(_ w: Win) throws -> CGRect {
        guard let r = AX.frame(w.el) else { throw Failure("Window unavailable. Refresh windows.") }
        return r
    }

    /// A sheet or modal dialog of the same app that holds the focus.
    static func popup(_ w: Win) -> Map? {
        guard let f = focused(w.pid), f.id != w.id else { return nil }
        let role = AX.string(f.el, kAXRoleAttribute) ?? "", sub = AX.string(f.el, kAXSubroleAttribute) ?? ""
        let modal = AX.bool(f.el, kAXModalAttribute) ?? false
        guard role == "AXSheet" || modal || sub == "AXDialog" || sub == "AXSystemDialog" else { return nil }
        // A sheet belongs to one window only.
        if role == "AXSheet", let p = AX.element(f.el, kAXParentAttribute), let pid = AX.windowID(p), pid != w.id, pid != f.id { return nil }
        var out: Map = ["window": f.id, "pid": Int(w.pid), "title": AX.string(f.el, kAXTitleAttribute) ?? "", "className": role == "AXSheet" ? "AXSheet" : "AXDialog"]
        if let r = AX.frame(f.el) { out["bounds"] = box(r) }
        return out
    }

    static func state(_ a: Map) throws -> Map {
        let w = try window(a)
        let v = AX.many(w.el, [kAXTitleAttribute, kAXMinimizedAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXSubroleAttribute, kAXRoleAttribute] as CFArray, 6)
        guard let v else { throw Failure("Window unavailable. Refresh windows.") }
        let title = v[0] as? String ?? ""
        if a.has("title") { try requireTitle(w, a.str("title")) }
        let minimized = (v[1] as? NSNumber)?.boolValue ?? false
        var out: Map = ["window": w.id, "pid": Int(w.pid), "active": foreground() == w.id, "minimized": minimized, "title": title, "app": appName(w.pid)]
        let pop = popup(w)
        out["enabled"] = pop == nil
        if let pop { out["popup"] = pop }
        if !minimized, let r = AX.frame(v[2], v[3]) { out["bounds"] = box(r) }
        let role = v[5] as? String ?? "", sub = v[4] as? String ?? ""
        if role == "AXSheet" || sub == "AXDialog" || sub == "AXSystemDialog" { out["className"] = role == "AXSheet" ? "AXSheet" : "AXDialog" }
        return out
    }

    static func requireTitle(_ w: Win, _ expected: String) throws {
        let t = title(w)
        if t.compare(expected, options: .caseInsensitive) != .orderedSame {
            throw Failure("The window title is \"\(t)\", not \"\(expected)\". Stopped before the next input. Inspect the window.")
        }
    }

    static func appName(_ pid: pid_t) -> String {
        NSRunningApplication(processIdentifier: pid)?.localizedName ?? ""
    }

    private static let furniture: Set<String> = ["com.apple.WindowManager", "com.apple.dock", "com.apple.controlcenter", "com.apple.notificationcenterui"]
    static func windows(_ a: Map) throws -> [Map] {
        let only = a.num("pid", 0), match = a.str("title", ""), exact = a.flag("exact")
        var rows: [Map] = [], seen = Set<pid_t>()
        let regular = Dictionary(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy != .prohibited && $0.processIdentifier != getpid() && !furniture.contains($0.bundleIdentifier ?? "") }
            .map { ($0.processIdentifier, $0) }, uniquingKeysWith: { x, _ in x })
        func add(_ id: Int, _ pid: pid_t, _ title: String, _ r: CGRect?, minimized: Bool = false) {
            guard let app = regular[pid], rows.count < 60 else { return }
            if exact ? title.compare(match, options: .caseInsensitive) != .orderedSame : !match.isEmpty && title.range(of: match, options: .caseInsensitive) == nil { return }
            var row: Map = ["window": id, "pid": Int(pid), "title": title, "app": app.localizedName ?? ""]
            if let file = app.bundleURL?.deletingPathExtension().lastPathComponent, file != app.localizedName { row["bundle"] = file }
            if let r { row["bounds"] = box(r) }
            if minimized { row["minimized"] = true }
            rows.append(row)
        }
        for w in onscreen() where w.layer == 0 && w.alpha > 0 && w.bounds.width >= 60 && w.bounds.height >= 40 && (only == 0 || only == Int(w.pid)) {
            guard let app = regular[w.pid], app.activationPolicy == .regular || !w.title.isEmpty else { continue }
            seen.insert(w.pid)
            add(w.id, w.pid, w.title, w.bounds)
        }
        // Minimized windows, and windows that Stage Manager has set aside, are not in
        // the on-screen list. Ask only apps that own such a window and show none.
        var hidden: [pid_t: Set<Int>] = [:]
        for w in onscreen(all: true) where w.layer == 0 && w.bounds.width >= 60 && w.bounds.height >= 40 && !seen.contains(w.pid) && (only == 0 || only == Int(w.pid)) {
            if regular[w.pid]?.activationPolicy == .regular { hidden[w.pid, default: []].insert(w.id) }
        }
        let owners = Array(hidden.keys).sorted()
        var found = [[(Int, String, CGRect?, Bool)]](repeating: [], count: owners.count)
        let gate = NSLock()
        DispatchQueue.concurrentPerform(iterations: owners.count) { i in
            let e = AXUIElementCreateApplication(owners[i])
            AXUIElementSetMessagingTimeout(e, 0.1)
            var part: [(Int, String, CGRect?, Bool)] = []
            for w in AX.elements(e, kAXWindowsAttribute) {
                guard let id = AX.windowID(w), hidden[owners[i]]!.contains(id), AX.string(w, kAXSubroleAttribute) != "AXUnknown" else { continue }
                part.append((id, AX.string(w, kAXTitleAttribute) ?? "", AX.frame(w), AX.bool(w, kAXMinimizedAttribute) == true))
            }
            gate.lock(); found[i] = part; gate.unlock()
        }
        for (i, pid) in owners.enumerated() { for w in found[i] { add(w.0, pid, w.1, w.2, minimized: w.3) } }
        // Name a blocking dialog on its owner's row, as the engine expects.
        let fg = front()
        if fg != 0, let f = focused(fg) {
            for i in rows.indices where rows[i]["pid"] as? Int == Int(fg) && rows[i]["window"] as? Int != f.id {
                if let w = try? window(rows[i]["window"] as! Int), let p = popup(w) { rows[i]["popup"] = p }
            }
        }
        return rows
    }

    static func focus(_ w: Win) throws {
        if foreground() == w.id { return }
        if AX.bool(w.el, kAXMinimizedAttribute) == true { AXUIElementSetAttributeValue(w.el, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
        let app = NSRunningApplication(processIdentifier: w.pid)
        if app?.isHidden == true { app?.unhide() }
        let until = nowMs() + 1500
        var round = 0
        repeat {
            // Setting the attributes directly works where cooperative activation is refused.
            AXUIElementSetAttributeValue(w.el, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(w.el, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(w.app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            if round > 0 { app?.activate(options: []) }
            round += 1
            let step = nowMs() + 250
            while nowMs() < step {
                if foreground() == w.id { return try settle(w) }
                try Session.pause(8)
            }
        } while nowMs() < until
        throw Failure("macOS did not switch focus. Inspect windows.")
    }

    /// Stage Manager and unminimizing move the window for a while after it has the
    /// focus. Coordinates are only good once the drawn frame matches the real one.
    private static func settle(_ w: Win) throws {
        let until = nowMs() + 900
        while nowMs() < until {
            if let r = AX.frame(w.el), let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(w.id)) as? [Map])?.first,
               info[kCGWindowIsOnscreen as String] as? Bool == true, let b = info[kCGWindowBounds as String] as? NSDictionary,
               let d = CGRect(dictionaryRepresentation: b), abs(d.minX - r.minX) < 1.5, abs(d.minY - r.minY) < 1.5, abs(d.width - r.width) < 1.5 { return }
            try Session.pause(8)
        }
    }

    static func place(_ a: Map) throws {
        let w = try window(a)
        switch a.str("mode", "bounds") {
        case "minimize": AXUIElementSetAttributeValue(w.el, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
        case "restore": AXUIElementSetAttributeValue(w.el, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        case "maximize":
            let r = Displays.work(containing: try bounds(w))
            try setBounds(w, r)
        default:
            var r = CGRect(x: try a.num("x"), y: try a.num("y"), width: try a.num("w"), height: try a.num("h"))
            if a.has("display") {
                let all = Displays.list(), i = try a.num("display")
                guard i >= 1, i <= all.count else { throw Failure("Unknown display.") }
                r.origin.x += all[i - 1].work.minX; r.origin.y += all[i - 1].work.minY
            }
            try setBounds(w, r)
        }
    }
    private static func setBounds(_ w: Win, _ r: CGRect) throws {
        var p = r.origin, s = r.size
        // Size, position, then size again: a window near an edge clamps the first size.
        for _ in 0..<2 {
            AXUIElementSetAttributeValue(w.el, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &p)!)
            AXUIElementSetAttributeValue(w.el, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &s)!)
        }
    }

    // MARK: launch

    static func locate(_ name: String) -> URL? {
        let ws = NSWorkspace.shared
        if name.contains("."), let u = ws.urlForApplication(withBundleIdentifier: name) { return u }
        let want = name.lowercased().replacingOccurrences(of: ".app", with: "")
        if let running = ws.runningApplications.first(where: {
            $0.activationPolicy == .regular && ($0.localizedName?.lowercased() == want || $0.bundleURL?.deletingPathExtension().lastPathComponent.lowercased() == want) }) {
            return running.bundleURL
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for dir in ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities", home + "/Applications", "/System/Library/CoreServices"] {
            guard let items = try? FileManager.default.contentsOfDirectory(atPath: dir) else { continue }
            if let hit = items.first(where: { $0.lowercased() == want + ".app" }) { return URL(fileURLWithPath: dir + "/" + hit) }
        }
        return nil
    }

    static func launch(_ name: String) throws -> Map {
        guard let url = locate(name) else { throw Failure("No installed app named \(name). Nothing launched.") }
        let conf = NSWorkspace.OpenConfiguration()
        conf.activates = true
        let done = DispatchSemaphore(value: 0)
        var pid: pid_t = 0, problem: String?
        NSWorkspace.shared.openApplication(at: url, configuration: conf) { app, err in
            pid = app?.processIdentifier ?? 0
            problem = err?.localizedDescription
            done.signal()
        }
        if done.wait(timeout: .now() + 15) == .timedOut { throw Failure("Still opening. Inspect windows later without relaunching.") }
        if let problem, pid == 0 { throw Failure("Could not open \(name): \(problem)") }
        return ["launched": name, "pid": Int(pid)]
    }
}

enum Displays {
    struct Item { let bounds: CGRect; let work: CGRect; let primary: Bool }
    /// AppKit measures from the bottom left. Everything here is top left, in points.
    static func list() -> [Item] {
        guard let main = NSScreen.screens.first else { return [] }
        func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: main.frame.height - r.maxY, width: r.width, height: r.height) }
        return NSScreen.screens.enumerated().map { Item(bounds: flip($1.frame), work: flip($1.visibleFrame), primary: $0 == 0) }
    }
    static func work(containing r: CGRect) -> CGRect {
        let c = CGPoint(x: r.midX, y: r.midY)
        return (list().first { $0.bounds.contains(c) } ?? list()[0]).work
    }
}
