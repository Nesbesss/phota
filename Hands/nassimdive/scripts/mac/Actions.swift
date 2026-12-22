import AppKit
import ApplicationServices

enum Actions {
    static func active(_ w: Win) throws {
        try Session.check()
        guard Apps.foreground() == w.id else { throw Failure("Window focus or popup changed. Inspect before continuing.") }
    }

    /// A call can block while the app shows a menu, so do not wait long for it.
    static func perform(_ e: AXUIElement, _ action: String, timeout: Float = 1.5) throws {
        try Input.arrived()
        try Session.check()
        Session.noteDispatch()
        AXUIElementSetMessagingTimeout(e, timeout)
        let r = AXUIElementPerformAction(e, action as CFString)
        AXUIElementSetMessagingTimeout(e, 0)
        if r != .success && r != .cannotComplete { throw Failure("The control refused \(action) (\(r.rawValue)).") }
    }

    // MARK: point checks

    /// The frontmost window at a point must be the target. Our own overlay does not count.
    static func checkPoint(_ p: CGPoint, _ w: Win) throws {
        // Stage Manager lays a shield over the screen while it swaps windows. Let it finish.
        let end = nowMs() + 1000
        while nowMs() < end, let top = Apps.onscreen().first(where: { $0.owner != "Window Server" && $0.pid != getpid() && $0.alpha > 0.01 && $0.bounds.contains(p) }),
              top.owner == "WindowManager" { try Session.pause(10) }
        // macOS lists a moving or enlarged pointer as a window. It never covers a click.
        let me = getpid(), pointer = Int(CGWindowLevelForKey(.cursorWindow))
        for i in Apps.onscreen() where i.pid != me && i.layer < pointer && i.alpha > 0.01 && i.bounds.contains(p) {
            if i.id == w.id || i.pid == w.pid && i.layer > 0 { return }
            // The Dock and window server draw full-screen helpers that pass clicks through.
            if i.layer != 0 && ["Dock", "Window Server", "WindowManager", "Control Center", "Notification Center", "Cua Driver"].contains(i.owner) && i.bounds.width > 800 && i.bounds.height > 600 { continue }
            // Screenshot tools and the like leave invisible layers that let clicks through.
            // Only the system knows, so ask it which window a click would reach.
            if i.pid != w.pid, receives(p, w) { return }
            if i.pid == w.pid && i.layer == 0 { throw Failure("Point (\(Int(p.x)), \(Int(p.y))) is outside the requested window or covered by window \(i.id).") }
            throw Failure("Point (\(Int(p.x)), \(Int(p.y))) is outside the requested window or covered by \(i.owner).")
        }
        throw Failure("Point (\(Int(p.x)), \(Int(p.y))) is outside the requested window or covered.")
    }

    /// True if a mouse press at this point would land in the window, or in a popup of its app.
    private static func receives(_ p: CGPoint, _ w: Win) -> Bool {
        let hit = DispatchQueue.main.sync { () -> Int in
            let height = NSScreen.screens.first?.frame.height ?? 0
            return NSWindow.windowNumber(at: NSPoint(x: p.x, y: height - p.y), belowWindowWithWindowNumber: 0)
        }
        return hit == w.id || Apps.onscreen().contains { $0.id == hit && $0.pid == w.pid && $0.layer > 0 }
    }

    private static func related(_ a: AXUIElement, _ b: AXUIElement) -> Bool {
        func climbs(_ from: AXUIElement, _ to: AXUIElement) -> Bool {
            var e: AXUIElement? = from
            for _ in 0..<14 { guard let c = e else { return false }; if CFEqual(c, to) { return true }; e = AX.element(c, kAXParentAttribute) }
            return false
        }
        return climbs(a, b) || climbs(b, a)
    }

    /// Resolve a control to a clickable point, or refuse.
    static func point(_ a: Map, _ w: Win) throws -> (CGPoint, Observed) {
        let (item, n) = try Scan.observed(a, w)
        Overlay.target(n.frame, item.name)
        if !n.enabled { throw Failure("Control is disabled.") }
        if a.flag("editOnly"), item.type != "Edit", item.type != "ComboBox" { throw Failure("Expected an editable control. Refresh ui.") }
        guard let f = n.frame else { throw Failure("Control has no visible bounds.") }
        let shown = f.intersection(item.clip)
        guard !shown.isNull, shown.width >= 2, shown.height >= 2 else { throw Failure("Control changed or left the screen. Refresh ui.") }
        // Menus float above every window, and the menu bar belongs to no window.
        if item.type == "MenuItem" { return (CGPoint(x: shown.midX, y: shown.midY), item) }
        var last: Error?
        for (fx, fy) in [(0.5, 0.5), (0.25, 0.5), (0.75, 0.5), (0.5, 0.25), (0.5, 0.75)] {
            let p = CGPoint(x: (shown.minX + shown.width * fx).rounded(.down), y: (shown.minY + shown.height * fy).rounded(.down))
            do {
                try checkPoint(p, w)
                if Overlay.isStop(p) { throw Failure("Point intersects a Stop button") }
                // Chromium answers from a cache that refreshes after the first question.
                for pass in 0..<3 {
                    var hit: AXUIElement?
                    guard AXUIElementCopyElementAtPosition(w.app, Float(p.x), Float(p.y), &hit) == .success, let hit else { return (p, item) }
                    if related(hit, item.el) { return (p, item) }
                    if pass == 2 {
                        let h = Node(hit)
                        throw Failure("Another element covers the control center (\(h?.type ?? h?.role ?? "unknown") \"\(String((h?.ownName ?? "").prefix(60)))\"). Inspect ui or shot.")
                    }
                    try Session.pause(12)
                }
            } catch let e as Failure { last = e }
        }
        throw last ?? Failure("Control covered. Inspect ui.")
    }

    static func click(_ a: Map) throws {
        let hasWindow = a.has("window"), w = hasWindow ? try Apps.window(a) : nil
        if a.has("control") {
            guard let w else { throw Failure("Expected a window with the control.") }
            try active(w)
            let (p, item) = try point(a, w)
            try Input.click(p, a) {
                guard let f = AX.frame(item.el), f.insetBy(dx: -1, dy: -1).contains(p) else { throw Failure("Control moved before click. Inspect ui.") }
            }
            return
        }
        let p = try Capture.translate(a, "x", "y", w)
        try Input.click(p, a) { if let w { try active(w); if !a.flag("popup") { try checkPoint(p, w) } } }
    }

    static func move(_ a: Map) throws {
        let w = a.has("window") ? try Apps.window(a) : nil
        let p = a.has("control") ? try point(a, w!).0 : try Capture.translate(a, "x", "y", w)
        if let w { try active(w) }
        Session.noteDispatch()
        try Input.move(p); try Input.verify(p)
    }

    // MARK: keyboard

    private static func focusGuard(_ a: Map, _ w: Win) throws -> () throws -> Void {
        guard a.has("control") else { return { try active(w) } }
        let (item, n) = try Scan.observed(a, w)
        Overlay.target(n.frame, item.name)
        func held() -> Bool {
            guard let f = AX.element(w.app, kAXFocusedUIElementAttribute) else { return false }
            return CFEqual(f, item.el) || related(f, item.el) && AX.string(f, kAXSubroleAttribute) != "AXSecureTextField"
        }
        var first = true
        return {
            try active(w)
            let end = nowMs() + (first ? 250 : 0)
            while !held() {
                if nowMs() >= end { throw Failure(first ? "Requested control lacks keyboard focus before typing." : "Requested control lost keyboard focus while typing.") }
                try Session.pause(5)
            }
            first = false
        }
    }

    static func key(_ a: Map) throws {
        let w = try Apps.window(a), g = try focusGuard(a, w)
        let guarded = {
            try g()
            if a.has("title") { try Apps.requireTitle(w, a.str("title")) }
        }
        let keys = try a.str("keys")
        guard ["cmd+a", "command+a", "meta+a"].contains(keys.lowercased()) else { return try Input.key(keys, hold: a.num("hold", 0), guarded: guarded) }
        try selectAll(w) { try Input.key(keys, hold: a.num("hold", 0), guarded: guarded) } check: { try guarded() }
    }

    /// Chromium runs Select All from its menu, a moment after the key. Text typed
    /// before that lands first, gets selected and is then overwritten.
    private static func selectAll(_ w: Win, send: () throws -> Void, check: () throws -> Void) throws {
        try check()
        let field = AX.element(w.app, kAXFocusedUIElementAttribute)
        /// Nil when the selection cannot be read.
        func selected() -> Bool? {
            guard let field, let n = Node(field), !n.secure, let v = n.valueText, !v.isEmpty, let r = AX.range(field, kAXSelectedTextRangeAttribute) else { return nil }
            return r.length >= v.utf16.count
        }
        if let field, let n = Node(field), !n.secure, ["AXTextField", "AXSearchField", "AXComboBox"].contains(n.role), n.value is String, n.valueText == "" { return }
        let before = selected()
        try send()
        let end = nowMs() + (before == false ? 250 : 60)
        while nowMs() < end {
            if before == false, selected() == true { return }
            try Session.pause(4)
        }
    }
    static func text(_ a: Map) throws {
        let w = try Apps.window(a)
        try Input.text(a.str("text"), guarded: focusGuard(a, w))
    }
    static func paste(_ a: Map) throws {
        let w = try Apps.window(a), g = try focusGuard(a, w), s = try a.str("text")
        try g()
        let board = NSPasteboard.general
        Session.noteDispatch()
        board.clearContents()
        guard board.setString(s, forType: .string) else { throw Failure("Could not set the clipboard.") }
        try Input.key("cmd+v", hold: 0, guarded: g)
    }

    // MARK: values

    private static func accepted(_ a: Map, _ actual: String, _ want: String) -> Bool {
        func lf(_ s: String) -> String { s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n") }
        return lf(actual) == lf(want) || (a["acceptedValues"] as? [String] ?? []).contains(actual)
    }

    static func value(_ a: Map) throws -> Map {
        let w = try Apps.window(a)
        try active(w)
        let (item, n) = try Scan.observed(a, w)
        guard let v = n.valueText ?? (item.type == "Edit" ? "" : nil) else { throw Failure("ValuePattern unavailable") }
        return ["window": w.id, "control": item.id, "value": v]
    }

    static func setValue(_ a: Map) throws -> Map {
        let w = try Apps.window(a), background = a.flag("background")
        if !background { try active(w) }
        try Input.arrived()
        let (item, n) = try Scan.observed(a, w)
        Overlay.target(n.frame, item.name)
        guard item.type == "Edit" || item.type == "ComboBox" && item.role == "AXComboBox" else { throw Failure("ValuePattern unavailable") }
        if !n.enabled { throw Failure("Control is disabled.") }
        guard let want = a["text"] as? String else { throw Failure("Expected a string: text") }
        if want.contains("\n"), item.role != "AXTextArea" { throw Failure("Unsupported control character. Newlines and tabs require a writable multiline editor.") }
        if item.web {
            // Chromium and WebKit fire input and change events for this write.
            guard AX.settable(item.el, kAXValueAttribute) else { throw Failure("ValuePattern unavailable") }
            try Session.check()
            if !background { AXUIElementSetAttributeValue(item.el, kAXFocusedAttribute as CFString, kCFBooleanTrue) }
            Session.noteDispatch()
            guard AXUIElementSetAttributeValue(item.el, kAXValueAttribute as CFString, want as CFString) == .success else { throw Failure("ValuePattern setter failed") }
        } else {
            // AppKit does not notify an app about AXValue writes. Replacing the
            // selection takes the same path as typing, so bindings do update.
            guard AX.settable(item.el, kAXSelectedTextAttribute), AX.settable(item.el, kAXSelectedTextRangeAttribute) else { throw Failure("ValuePattern unavailable") }
            guard AXUIElementSetAttributeValue(item.el, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success else { throw Failure("ValuePattern unavailable") }
            var all = CFRange(location: 0, length: (n.valueText ?? "").utf16.count)
            try Session.check()
            Session.noteDispatch()
            guard AXUIElementSetAttributeValue(item.el, kAXSelectedTextRangeAttribute as CFString, AXValueCreate(.cfRange, &all)!) == .success,
                  AXUIElementSetAttributeValue(item.el, kAXSelectedTextAttribute as CFString, want as CFString) == .success else { throw Failure("ValuePattern setter failed") }
        }
        let end = nowMs() + 250
        while true {
            let v = Node(item.el)?.valueText ?? ""
            if accepted(a, v, want) { return ["window": w.id, "control": item.id, "value": v] }
            if nowMs() >= end { throw Failure("ValuePattern setter failed verification.") }
            try Session.pause(4)
        }
    }

    static func scrollIntoView(_ a: Map) throws -> Map {
        let w = try Apps.window(a)
        if !a.flag("background") { try active(w) }
        try Input.arrived()
        let (item, n) = try Scan.observed(a, w)
        Overlay.target(n.frame, item.name)
        if !n.enabled { throw Failure("Control is disabled.") }
        guard AX.actions(item.el).contains("AXScrollToVisible") else { throw Failure("ScrollItemPattern unavailable") }
        try perform(item.el, "AXScrollToVisible")
        return ["window": w.id, "control": item.id, "scrolled": true]
    }

    // MARK: selection

    private static func normal(_ s: String) -> String { s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased() }

    /// Every option below a menu or list, without opening submenus.
    private static func options(_ root: AXUIElement) -> [(AXUIElement, String, Bool)] {
        var out: [(AXUIElement, String, Bool)] = [], stack = [root], seen = 0
        while let e = stack.popLast(), seen < 3000 {
            seen += 1
            guard let n = Node(e) else { continue }
            // Chrome puts the text of a select option in its value.
            let name = n.ownName.isEmpty ? n.valueText ?? "" : n.ownName
            if ["AXMenuItem", "AXRow", "AXStaticText"].contains(n.role), !name.isEmpty { out.append((e, name, n.enabled)); continue }
            stack.append(contentsOf: n.children.reversed())
        }
        return out
    }
    private static func pick(_ list: [(AXUIElement, String, Bool)], _ want: String, exact: Bool) throws -> (AXUIElement, String)? {
        let key = normal(want)
        var hits = list.filter { normal($0.1) == key }
        if hits.isEmpty && !exact { hits = list.filter { normal($0.1).contains(key) } }
        if hits.count > 1 { throw Failure("Ambiguous option. Specify a unique label.") }
        guard let h = hits.first else { return nil }
        if !h.2 { throw Failure("Option is disabled.") }
        return (h.0, h.1)
    }

    static func selectItem(_ a: Map) throws -> Map {
        let w = try Apps.window(a)
        try active(w)
        try Input.arrived()
        let (item, n) = try Scan.observed(a, w)
        Overlay.target(n.frame, item.name)
        if !n.enabled { throw Failure("Control is disabled.") }
        let want = try a.str("option"), exact = a.flag("exact")
        func done(_ name: String) -> Map { ["window": w.id, "control": item.id, "selected": name] }
        // A row or tab names itself.
        if ["ListItem", "TreeItem", "TabItem", "RadioButton"].contains(item.type), normal(item.name) == normal(want) {
            if item.role == "AXRow", AX.settable(item.el, kAXSelectedAttribute) {
                Session.noteDispatch()
                if AXUIElementSetAttributeValue(item.el, kAXSelectedAttribute as CFString, kCFBooleanTrue) == .success { return done(item.name) }
            }
            if AX.actions(item.el).contains(kAXPressAction) { try perform(item.el, kAXPressAction); return done(item.name) }
        }
        guard item.role == "AXPopUpButton" || item.role == "AXMenuButton" else { throw Failure("SelectionItemPattern unavailable") }
        if normal(n.valueText ?? "") == normal(want) { return done(n.valueText ?? want) }
        // Open the native menu, choose by exact element, never by position.
        let start = nowMs()
        let opener = item.el
        DispatchQueue.global(qos: .userInteractive).async {
            // The call returns only when the menu closes in some apps.
            AXUIElementPerformAction(opener, kAXPressAction as CFString)
        }
        Session.noteDispatch()
        var found: (AXUIElement, String)?, menu: AXUIElement?
        while nowMs() - start < 1200 {
            try Session.pause(6)
            menu = AX.elements(item.el, kAXChildrenAttribute).first { AX.string($0, kAXRoleAttribute) == "AXMenu" }
            if menu == nil, let f = AX.element(w.app, kAXFocusedUIElementAttribute) {
                let r = AX.string(f, kAXRoleAttribute)
                if r == "AXMenu" { menu = f } else if r == "AXMenuItem" { menu = AX.element(f, kAXParentAttribute) }
            }
            guard let menu, let r = AX.frame(menu), r.width > 1 else { continue }
            let list = options(menu)
            if list.isEmpty { continue }
            do { found = try pick(list, want, exact: exact) } catch { closeMenu(w, item.el); throw error }
            if found != nil { break }
            if nowMs() - start > 250 { break }
        }
        guard let found else {
            closeMenu(w, item.el)
            throw Failure(menu == nil ? "The list did not open." : "Option not found.")
        }
        AXUIElementSetMessagingTimeout(found.0, 1)
        _ = AXUIElementPerformAction(found.0, kAXPressAction as CFString)
        func collapse() { if item.web, AX.bool(item.el, kAXExpandedAttribute) == true { AXUIElementPerformAction(item.el, kAXPressAction as CFString) } }
        // Chrome keeps the menu open after a choice. A second press closes it at once, where
        // Escape takes 300 ms. Send it now, so that closing and confirming overlap.
        let chrome = Apps.browsers.contains(w.pid)
        if chrome { collapse() }
        // Prove the choice from the control, and that the menu is gone.
        let end = nowMs() + 900
        while nowMs() < end {
            if let v = Node(item.el)?.valueText, normal(v) == normal(found.1) {
                if !chrome { collapse() }
                closeMenu(w, item.el)
                return done(found.1)
            }
            try Session.pause(4)
        }
        closeMenu(w, item.el)
        if item.role == "AXMenuButton" { return done(found.1) }
        throw Failure("The selection was not confirmed. Inspect before continuing.")
    }
    /// Chrome applies a pressed option but leaves its native menu open, and an open
    /// or fading menu swallows the next click. Close it and see it gone.
    private static func closeMenu(_ w: Win, _ control: AXUIElement) {
        let level = Int(CGWindowLevelForKey(.popUpMenuWindow))
        func shown() -> Bool { Apps.onscreen().contains { $0.pid == w.pid && $0.layer == level } }
        // The window goes first. The control stays expanded until the app leaves its menu loop.
        func open() -> Bool { shown() || AX.bool(control, kAXExpandedAttribute) == true }
        for round in 0..<4 where open() {
            if round > 0, shown() { try? Input.key("escape", hold: 0) {} }
            let end = nowMs() + (round == 0 ? 60 : 400)
            while open(), nowMs() < end { usleep(4000) }
        }
    }

    // MARK: Ghost Lane

    static func activate(_ a: Map, _ response: inout Map) throws -> Map {
        let w = try Apps.window(a), background = a.flag("background")
        if !background { try active(w) }
        try Input.arrived()
        let (item, n) = try Scan.observed(a, w)
        Overlay.target(n.frame, item.name)
        if !n.enabled { throw Failure("Activation target changed or disabled.") }
        let want = a.str("action", "auto"), acts = AX.actions(item.el)
        var row: Map = ["control": item.id]
        if background { row["background"] = true }
        func evidence(_ n: Node) -> Map {
            var m: Map = [:]
            Scan.addState(item.el, n, item.type, &m, web: item.web, full: false)
            return m.filter { ["toggle", "selected"].contains($0.key) }
        }
        let expandable = AX.get(item.el, kAXExpandedAttribute) as? NSNumber
        var kind: String?, unchanged = false, act: (() throws -> Void)?
        if want == "expand" || want == "collapse" {
            if let e = expandable {
                kind = want; unchanged = e.boolValue == (want == "expand")
                act = {
                    try Session.check(); Session.noteDispatch()
                    if AXUIElementSetAttributeValue(item.el, kAXExpandedAttribute as CFString, want == "expand" ? kCFBooleanTrue : kCFBooleanFalse) != .success { try perform(item.el, kAXPressAction, timeout: 0.5) }
                }
            }
        } else if acts.contains(kAXPressAction) || acts.contains("AXOpen") || acts.contains(kAXPickAction) {
            let name = acts.contains(kAXPressAction) ? kAXPressAction : acts.contains("AXOpen") ? "AXOpen" : kAXPickAction
            kind = item.type == "CheckBox" ? "toggle" : ["RadioButton", "TabItem"].contains(item.type) ? "select" : "invoke"
            if want != "auto", want != kind { kind = nil } else {
                unchanged = kind == "select" && evidence(n)["selected"] as? Bool == true
                act = { try perform(item.el, name, timeout: 0.5) }
            }
        } else if (want == "auto" || want == "select"), item.role == "AXRow", AX.settable(item.el, kAXSelectedAttribute) {
            kind = "select"; unchanged = n.selected == true
            act = { try Session.check(); Session.noteDispatch(); AXUIElementSetAttributeValue(item.el, kAXSelectedAttribute as CFString, kCFBooleanTrue) }
        }
        guard let kind, let act else {
            if !background { throw Failure("ActivationPattern unavailable") }
            row["activated"] = false; row["needsForeground"] = true
            row.forEach { response[$0.key] = $0.value }
            return row
        }
        let before = evidence(n)
        if unchanged { row["unchanged"] = true } else {
            try act()
            let end = nowMs() + 120
            while !before.isEmpty, nowMs() < end {
                if let m = Node(item.el) { let e = evidence(m); if !NSDictionary(dictionary: e).isEqual(to: before) { break } }
                try Session.pause(6)
            }
        }
        row["activated"] = true; row["pattern"] = kind
        if let m = Node(item.el) { evidence(m).forEach { row[$0.key] = $0.value } }
        row.forEach { response[$0.key] = $0.value }
        return row
    }

    // MARK: open panels

    /// Choose one file in the Open panel that belongs to a window.
    static func filePick(_ a: Map) throws -> Map {
        let w = try Apps.window(a), path = try a.str("path"), end = nowMs() + Double(a.num("ms", 5000))
        var dir: ObjCBool = false
        guard path.hasPrefix("/"), FileManager.default.fileExists(atPath: path, isDirectory: &dir), !dir.boolValue else { throw Failure("Native file path rejected: not an existing file.") }
        var id: Int?
        while id == nil {
            id = Apps.popup(w)?["window"] as? Int
            if id == nil { if nowMs() >= end { throw Failure("Window unavailable: no Open panel belongs to this window.") }; try Session.pause(20) }
        }
        let panel = try Apps.window(id!)
        func button() -> AXUIElement? {
            if let b = AX.element(panel.el, kAXDefaultButtonAttribute) { return b }
            var stack = [panel.el], seen = 0
            while let e = stack.popLast(), seen < 500 { seen += 1; if let n = Node(e) { if n.role == "AXButton", ["Open", "Choose", "Upload"].contains(n.title) { return e }; stack.append(contentsOf: n.children) } }
            return nil
        }
        guard button() != nil else { throw Failure("Window unavailable: the dialog is not an Open panel.") }
        // Go to Folder accepts an absolute path in every Open panel.
        try Input.key("cmd+shift+g", hold: 0) { try Session.check() }
        var field: AXUIElement?
        while field == nil {
            try Session.pause(20)
            if let f = AX.element(w.app, kAXFocusedUIElementAttribute), AX.string(f, kAXRoleAttribute) == "AXTextField" || AX.string(f, kAXRoleAttribute) == "AXComboBox", AX.string(f, kAXSubroleAttribute) != "AXSearchField" { field = f }
            if nowMs() >= end { throw Failure("The Go to Folder field did not appear.") }
        }
        try Input.key("cmd+a", hold: 0) { try Session.check() }
        try Input.text(path) { try Session.check() }
        while AX.string(field!, kAXValueAttribute) != path { if nowMs() >= end { throw Failure("The file path was not accepted.") }; try Session.pause(15) }
        try Session.pause(120)
        try Input.key("enter", hold: 0) { try Session.check() }
        // Wait for the path sheet to leave, then for Open to become available.
        while let f = AX.element(w.app, kAXFocusedUIElementAttribute), CFEqual(f, field!), nowMs() < end { try Session.pause(20) }
        try Session.pause(150)
        if let open = button(), Apps.popup(w) != nil {
            while AX.bool(open, kAXEnabledAttribute) != true { if nowMs() >= end { throw Failure("The Open button stayed disabled.") }; try Session.pause(20) }
            try perform(open, kAXPressAction, timeout: 0.6)
        }
        while Apps.popup(w) != nil { if nowMs() >= end { throw Failure("Open panel did not close.") }; try Session.pause(20) }
        return ["window": w.id, "closed": true, "file": (path as NSString).lastPathComponent]
    }
}
