import AppKit
import ApplicationServices

final class Observed {
    let id: Int, el: AXUIElement, window: Int, pid: pid_t, web: Bool
    let role: String, type: String, ownName: String
    var name: String
    let clip: CGRect
    init(id: Int, el: AXUIElement, window: Int, pid: pid_t, web: Bool, role: String, type: String, ownName: String, name: String, clip: CGRect) {
        self.id = id; self.el = el; self.window = window; self.pid = pid; self.web = web
        self.role = role; self.type = type; self.ownName = ownName; self.name = name; self.clip = clip
    }
}

final class Row {
    var map: Map
    let type: String
    let unnamed: Bool
    let offscreen: Bool
    var frame: CGRect?
    var item: Observed?
    var parts: [String] = []
    var drop = false
    init(_ m: Map, type: String, unnamed: Bool, offscreen: Bool, frame: CGRect?) { map = m; self.type = type; self.unnamed = unnamed; self.offscreen = offscreen; self.frame = frame }
}

enum Scan {
    private static var ids: [AXKey: Int] = [:]
    private static var nextId = 1
    private(set) static var controls: [Int: Observed] = [:]
    static let nodeLimit = 6000

    static func id(for e: AXUIElement) -> Int {
        let k = AXKey(el: e)
        if let i = ids[k] { return i }
        if ids.count > 60000 { ids.removeAll() }
        let i = nextId; nextId += 1
        ids[k] = i
        return i
    }

    private static let scrollTargets: Set<String> = ["Button", "Edit", "ComboBox", "CheckBox", "RadioButton", "Hyperlink", "TabItem", "MenuItem", "ListItem", "DataItem", "Slider", "Spinner", "TreeItem"]
    /// Their label already covers what is inside.
    private static let leaves: Set<String> = ["Button", "CheckBox", "RadioButton", "TabItem", "Hyperlink", "Edit", "Slider", "Image", "Text", "Spinner", "ProgressBar", "ComboBox"]
    private static let skipped: Set<String> = ["AXScrollBar", "AXGrowArea", "AXRuler", "AXSplitter", "AXValueIndicator", "AXMatte", "AXLayoutItem", "AXColumn"]

    /// The page inside a browser window, or nil for a native window.
    static func page(_ w: Win) -> AXUIElement? {
        var queue = [w.el], i = 0, best: (AXUIElement, CGFloat)?
        let attrs = [kAXRoleAttribute, kAXChildrenAttribute, kAXPositionAttribute, kAXSizeAttribute] as CFArray
        while i < queue.count && i < 400 {
            let e = queue[i]; i += 1
            guard let v = AX.many(e, attrs, 4), let role = v[0] as? String else { continue }
            if role == "AXWebArea" {
                let r = AX.frame(v[2], v[3]) ?? .zero, area = r.width * r.height
                if area > (best?.1 ?? 0) { best = (e, area) }
                continue
            }
            if ["AXToolbar", "AXTabGroup", "AXButton", "AXTextField", "AXStaticText", "AXMenuButton", "AXPopUpButton", "AXTable", "AXOutline"].contains(role) && role != "AXTabGroup" { continue }
            queue.append(contentsOf: v[1] as? [AXUIElement] ?? [])
        }
        return best?.0
    }

    struct Options {
        var page = true, includeText = false, limit = 60, match = "", exact = false, offscreen = true
        init(_ a: Map) {
            page = a.str("scope", "window") == "page"
            includeText = a.flag("includeText")
            limit = a.num("limit", 60)
            match = a.str("title", "")
            exact = a.flag("exact") || a.str("op", "") == "until"
            offscreen = a.str("op", "") != "until"
        }
        var key: String { "\(page)|\(includeText)|\(limit)|\(match)|\(exact)" }
    }

    private final class Walk {
        let w: Win, o: Options, deadline: Double, focus: AXKey?
        var rows: [Row] = [], sinks: [Row] = []
        var nodes = 0, visible = 0, hidden = 0
        var visibleCut = false, offscreenCut = false, timedOut = false, cancelled = false
        var document: (el: AXUIElement, area: CGFloat)?
        init(_ w: Win, _ o: Options, _ deadline: Double) {
            self.w = w; self.o = o; self.deadline = deadline
            focus = AX.element(w.app, kAXFocusedUIElementAttribute).map(AXKey.init)
        }

        func visit(_ e: AXUIElement, clip: CGRect, web: Bool, quiet: Bool, depth: Int) {
            if timedOut || depth > 90 { return }
            nodes += 1
            if nodes > Scan.nodeLimit { visibleCut = true; offscreenCut = true; return }
            if nodes & 15 == 0 {
                if nowMs() >= deadline { timedOut = true; return }
                if Session.reason != nil { cancelled = true; timedOut = true; return }
            }
            guard let n = Node(e) else { return }
            if n.secure || Scan.skipped.contains(n.role) { return }
            if n.role == "AXWebArea", !web, let r = n.frame, r.width * r.height > document?.area ?? 0 { document = (e, r.width * r.height) }
            let web = web || n.role == "AXWebArea"
            var clip = clip
            if n.role == "AXMenu" {
                // Closed menus stay in the tree with no size.
                guard let r = n.frame, r.width > 1, r.height > 1 else { return }
                clip = r
            } else if n.role == "AXScrollArea" || n.role == "AXWebArea", let r = n.frame, r.width > 0, r.height > 0 {
                clip = clip.intersection(r)
            }
            var quiet = quiet, sink: Row?
            // Rows that only say what their parent already says cost tokens.
            let type = n.type
            let structural = type == nil || type == "Group" && n.ownName.isEmpty || web && n.role == "AXRow" || n.role == "AXHeading"
            if !structural, let type, !(quiet && type == "Text" && !o.includeText) {
                let row = make(e, n, type, clip, web)
                if let row {
                    rows.append(row)
                    if row.unnamed { sink = row }
                }
                if type == "ListItem" || type == "TreeItem" { quiet = true }
                if type == "Text" || type == "MenuItem" && n.ownName.isEmpty { feed(n.ownName) }
                if Scan.leaves.contains(type) && (sink == nil || type == "Edit" || type == "Text" || type == "Slider") {
                    // An open menu or list still belongs to its button.
                    if type == "ComboBox" || n.role == "AXMenuButton" {
                        for c in n.children { if let r = AX.string(c, kAXRoleAttribute), r == "AXMenu" { visit(c, clip: clip, web: false, quiet: false, depth: depth + 1) } }
                    }
                    return
                }
            } else if type == "Text" { feed(n.ownName); return }
            if let sink { sinks.append(sink) }
            defer { if sink != nil { sinks.removeLast() } }
            for c in children(e, n, web) { visit(c, clip: clip, web: web, quiet: quiet, depth: depth + 1); if timedOut { return } }
        }

        func feed(_ s: String) {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { return }
            for k in sinks where k.parts.count < 12 { k.parts.append(t) }
        }

        /// A native table can hold thousands of rows. Read the visible ones.
        func children(_ e: AXUIElement, _ n: Node, _ web: Bool) -> [AXUIElement] {
            guard !web, n.role == "AXTable" || n.role == "AXOutline", n.children.count > 40 else { return n.children }
            let shown = AX.elements(e, kAXVisibleRowsAttribute)
            guard !shown.isEmpty else { return n.children }
            var total: CFIndex = 0
            if AXUIElementGetAttributeValueCount(e, kAXRowsAttribute as CFString, &total) == .success, total > shown.count { offscreenCut = true }
            return (AX.element(e, kAXHeaderAttribute).map { [$0] } ?? []) + shown
        }

        func make(_ e: AXUIElement, _ n: Node, _ type: String, _ clip: CGRect, _ web: Bool) -> Row? {
            var own = n.ownName
            if own.isEmpty, let t = n.titleElement, let l = Node(t) {
                own = l.ownName
                // A label can wrap its text in child elements.
                if own.isEmpty { own = l.children.prefix(4).compactMap { Node($0)?.ownName }.filter { !$0.isEmpty }.joined(separator: " ") }
            }
            // AppKit reports a pop-up's current choice as its title.
            if n.role == "AXPopUpButton", !web, own == n.valueText { own = n.desc == own ? "" : n.desc }
            if own.isEmpty, type == "Edit" || type == "ComboBox" { own = n.placeholder }
            if own.isEmpty, type == "Button" || type == "Image" { own = n.help }
            let trimmed = type == "Text" ? own.trimmingCharacters(in: .whitespacesAndNewlines) : own
            if type == "Text" && trimmed.isEmpty { return nil }
            let canAggregate = trimmed.isEmpty && ["Button", "Hyperlink", "ListItem", "TreeItem", "CheckBox", "RadioButton", "TabItem", "MenuItem", "ComboBox"].contains(type)
            if trimmed.isEmpty && !canAggregate && !["Edit", "Document", "ComboBox", "Slider"].contains(type) { return nil }
            if !o.match.isEmpty {
                guard o.exact ? trimmed.compare(o.match, options: .caseInsensitive) == .orderedSame : trimmed.range(of: o.match, options: .caseInsensitive) != nil else { return nil }
            }
            guard let frame = n.frame else { return nil }
            let shown = frame.intersection(clip)
            let on = !shown.isNull && shown.width >= 2 && shown.height >= 2
            let id = Scan.id(for: e)
            var m: Map = ["control": id, "type": type, "name": String(trimmed.prefix(180)), "enabled": n.enabled]
            if trimmed.utf16.count > 180 { m["truncated"] = true }
            if !on {
                guard o.offscreen, o.includeText && type == "Text" && trimmed.count <= 240 || Scan.scrollTargets.contains(type) else { return nil }
                if hidden >= (o.includeText ? 220 : 120) { offscreenCut = true; return nil }
                hidden += 1
                m["offscreen"] = true
                if !n.enabled { m["disabled"] = true }
            } else {
                if visible >= o.limit { visibleCut = true; return nil }
                visible += 1
                m["x"] = Int(shown.midX.rounded(.down)); m["y"] = Int(shown.midY.rounded(.down))
                m["bounds"] = box(shown)
            }
            m["focused"] = focus == AXKey(el: e)
            Scan.addState(e, n, type, &m, web: web, full: on)
            let row = Row(m, type: type, unnamed: canAggregate, offscreen: !on, frame: on ? shown : nil)
            row.item = Observed(id: id, el: e, window: w.id, pid: w.pid, web: web, role: n.role, type: type, ownName: n.ownName, name: trimmed, clip: clip)
            return row
        }

        /// Name a row from the text inside it, and a bare field from the label beside it.
        func finish() {
            let labels = rows.filter { $0.type == "Text" && $0.frame != nil }
            for r in rows {
                if r.unnamed {
                    let s = r.parts.joined(separator: " ")
                    if s.isEmpty { r.drop = r.type != "ComboBox" && r.type != "Button" && r.type != "CheckBox" && r.type != "RadioButton" }
                    else { r.map["name"] = String(s.prefix(180)); if s.utf16.count > 180 { r.map["truncated"] = true }; r.item?.name = s }
                }
                guard (r.map["name"] as? String)?.isEmpty == true, r.type == "Edit" || r.type == "ComboBox" || r.type == "Slider", let f = r.frame else { continue }
                var best: (String, CGFloat)?
                for l in labels {
                    guard let g = l.frame, let t = l.map["name"] as? String, t.count <= 60 else { continue }
                    let left = f.minX - g.maxX, above = f.minY - g.maxY
                    var d: CGFloat?
                    if left >= -2, left <= 160, abs(g.midY - f.midY) <= max(8, f.height / 2) { d = left }
                    else if above >= -2, above <= 22, abs(g.minX - f.minX) <= 24 { d = above + 40 }
                    if let d, d < (best?.1 ?? .infinity) { best = (t, d) }
                }
                if let best {
                    let t = best.0.trimmingCharacters(in: CharacterSet(charactersIn: ": ").union(.whitespacesAndNewlines))
                    r.map["name"] = t; r.item?.name = t
                } else if r.map["multiline"] as? Bool == true {
                    // A document editor such as TextEdit has no name. Windows Notepad calls it this.
                    r.map["name"] = "Text editor"; r.item?.name = "Text editor"
                }
            }
        }
    }

    static func addState(_ e: AXUIElement, _ n: Node, _ type: String, _ m: inout Map, web: Bool, full: Bool) {
        switch type {
        case "CheckBox":
            if let v = n.number { m["toggle"] = v == 0 ? "Off" : v == 1 ? "On" : "Indeterminate" }
        case "RadioButton", "TabItem": m["selected"] = n.number.map { $0 != 0 } ?? n.selected ?? false
        case "ListItem", "TreeItem": if let s = n.selected { m["selected"] = s }
        case "MenuItem": if n.selected == true { m["selected"] = true }
        case "Slider", "Spinner", "ProgressBar": if let v = n.valueText { m["value"] = v }
        case "Edit", "ComboBox":
            let popup = n.role == "AXPopUpButton"
            if var v = n.valueText {
                if v.utf16.count > 4096 { v = String(v.prefix(4096)); m["valueCut"] = true }
                m["value"] = v
            } else if !popup { m["value"] = "" }
            if !popup, full {
                if AX.settable(e, kAXValueAttribute) || AX.settable(e, kAXSelectedTextAttribute) { m["writable"] = true } else { m["readOnly"] = true }
                if n.role == "AXTextArea" { m["multiline"] = true }
            }
        default: break
        }
    }

    // MARK: cached rows

    private struct Mirror { let key: String; let seq: Int; let at: Double; let view: Map }
    private static var mirrors: [Int: Mirror] = [:]
    static func forget(_ window: Int) { mirrors[window] = nil }

    /// A number that changes when a window loads another document, even one with the
    /// same title and text. Every load has a new root element.
    private static var documents: [Int: (el: AXUIElement, id: Int)] = [:]
    private static func documentID(_ window: Int, _ root: AXUIElement) -> Int {
        if let d = documents[window], CFEqual(d.el, root) { return d.id }
        let id = (documents[window]?.id ?? 0) + 1
        documents[window] = (root, id)
        return id
    }

    static func ui(_ a: Map) throws -> Map {
        let w = try Apps.window(a)
        if a.has("control") { return try single(a, w) }
        let o = Options(a)
        if !a.flag("fresh"), let m = mirrors[w.id], m.key == o.key, m.seq == Dirty.snapshot(w.pid).seq, nowMs() - m.at < 2500, m.at > Session.dispatchAt {
            var v = m.view; v["mirrorHit"] = true
            return v
        }
        // A browser builds its tree after the first request. Wait for it once.
        if let since = Apps.fresh[w.pid] {
            while nowMs() - since < 1500 {
                if o.page || w.web, let p = page(w), let n = Node(p), !n.children.isEmpty { break }
                if !w.web && nowMs() - since > 250 { break }
                try Session.pause(25)
            }
            Apps.fresh[w.pid] = nil
        }
        return try walk(w, o, deadline: nowMs() + 1500)
    }

    static func walk(_ w: Win, _ o: Options, deadline: Double) throws -> Map {
        let before = Dirty.snapshot(w.pid).seq, started = nowMs()
        let bounds = try Apps.bounds(w)
        let walk = Walk(w, o, deadline)
        let root = o.page ? page(w) : nil
        walk.visit(root ?? w.el, clip: bounds, web: false, quiet: false, depth: 0)
        if root == nil && o.match.isEmpty { menuBar(walk) }
        if walk.cancelled { throw Cancelled() }
        walk.finish()
        var list: [Row] = walk.rows.filter { !$0.drop }
        if !o.includeText { list = list.filter { !$0.offscreen } + list.filter { $0.offscreen } }
        controls.removeAll(keepingCapacity: true)
        for r in list { if let i = r.item { controls[i.id] = i } }
        let cut = walk.timedOut || walk.visibleCut || walk.offscreenCut
        var out: Map = ["window": w.id, "controls": list.map { $0.map }, "partial": cut, "timedOut": walk.timedOut,
                        "visibleCut": walk.visibleCut, "offscreenCut": walk.offscreenCut, "title": Apps.title(w), "app": Apps.appName(w.pid)]
        if let d = walk.document { out["document"] = documentID(w.id, d.el) }
        if !walk.timedOut, Dirty.snapshot(w.pid).seq == before { mirrors[w.id] = Mirror(key: o.key, seq: before, at: started, view: out) } else { forget(w.id) }
        return out
    }

    /// The Mac menu bar lives outside the window, but its commands belong to it.
    private static func menuBar(_ walk: Walk) {
        guard Apps.front() == walk.w.pid, let bar = AX.element(walk.w.app, kAXMenuBarAttribute) else { return }
        for item in AX.elements(bar, kAXChildrenAttribute).dropFirst() {
            walk.visit(item, clip: CGRect(x: -1e5, y: -1e5, width: 2e5, height: 2e5), web: false, quiet: false, depth: 1)
        }
    }

    /// One known control, without expiring the other IDs.
    private static func single(_ a: Map, _ w: Win) throws -> Map {
        let (item, n) = try observed(a, w)
        guard let f = n.frame else { throw Failure("Control has no visible bounds.") }
        let shown = f.intersection(item.clip)
        var m: Map = ["control": item.id, "type": item.type, "name": String(item.name.prefix(180)), "enabled": n.enabled]
        if item.name.utf16.count > 180 { m["truncated"] = true }
        if shown.isNull || shown.width < 2 || shown.height < 2 {
            guard a.flag("allowOffscreen") else { throw Failure("Control changed or left the screen. Refresh ui.") }
            m["offscreen"] = true
        } else {
            m["x"] = Int(shown.midX.rounded(.down)); m["y"] = Int(shown.midY.rounded(.down)); m["bounds"] = box(shown)
        }
        m["focused"] = AX.element(w.app, kAXFocusedUIElementAttribute).map { CFEqual($0, item.el) } ?? false
        addState(item.el, n, item.type, &m, web: item.web, full: true)
        return ["window": w.id, "controls": [m], "partial": false]
    }

    /// Prove that an ID still names the same live control.
    static func observed(_ a: Map, _ w: Win) throws -> (Observed, Node) {
        let id = try a.num("control")
        guard let item = controls[id], item.window == w.id else { throw Failure("Unknown control \(id). Refresh ui.") }
        guard let n = Node(item.el), n.role == item.role, n.type == item.type, n.ownName == item.ownName || item.type == "ComboBox" else {
            throw Failure("Stale control. Refresh ui.")
        }
        if n.secure { throw Failure("Password read-back refused") }
        return (item, n)
    }

    // MARK: settle

    private static let compared = ["type", "name", "enabled", "focused", "x", "y", "offscreen", "toggle", "selected", "value", "readOnly"]
    private static func same(_ a: Map, _ b: Map) -> Bool {
        guard let x = a["controls"] as? [Map], let y = b["controls"] as? [Map], x.count == y.count else { return false }
        for (l, r) in zip(x, y) { for k in compared where !((l[k] as? NSObject) == (r[k] as? NSObject)) { return false } }
        return true
    }

    /// Wait for the app to react and go quiet, then return that view.
    static func settle(_ a: Map) throws -> Map {
        let w = try Apps.window(a), o = Options(a)
        let quiet = Double(a.num("quietMs", 40)), end = nowMs() + Double(a.num("ms", 800))
        let since = Session.dispatchAt > 0 ? Session.dispatchAt : nowMs(), base = Session.dispatchSeq
        var previous: Map?, stable = 0.0, walks = 0
        while true {
            guard Apps.foreground() == w.id else { throw Failure("Window focus or popup changed. Inspect before continuing.") }
            var d = Dirty.snapshot(w.pid)
            // Once the reaction has begun, let it finish before paying for a walk.
            while d.seq > base, nowMs() - d.at < quiet, nowMs() < end {
                try Session.pause(max(1, min(quiet - (nowMs() - d.at), 8)))
                d = Dirty.snapshot(w.pid)
            }
            let view = try walk(w, o, deadline: max(end, nowMs() + 150))
            walks += 1
            let after = Dirty.snapshot(w.pid), t = nowMs(), clean = after.seq == d.seq && view["timedOut"] as? Bool != true
            let equal = clean && previous.map { same($0, view) } ?? false
            if !equal { stable = t }
            let reacted = after.seq > base
            // Silence proves nothing early on: the app may not have reacted yet.
            let settled = clean && (reacted ? t - after.at >= quiet : equal && t - stable >= quiet && t - since >= 120)
            if settled || t >= end {
                let st = try Apps.state(["window": w.id])
                return ["state": st, "ui": view, "settled": settled, "walks": walks]
            }
            previous = view
            let wait = reacted ? quiet - (t - after.at) : max(quiet - (t - stable), 120 - (t - since))
            let until = min(end, t + max(1, wait))
            while nowMs() < until, Dirty.snapshot(w.pid).seq == after.seq { try Session.pause(min(8, max(1, until - nowMs()))) }
        }
    }

    static func until(_ a: Map) throws -> Map {
        let w = try Apps.window(a), end = nowMs() + Double(a.num("ms", 2000)), start = nowMs()
        repeat {
            guard Apps.foreground() == w.id else { throw Failure("Focus changed while waiting for a control. Inspect state.") }
            var v = try walk(w, Options(a), deadline: nowMs() + 1500)
            let hits = v["controls"] as? [Map] ?? []
            if hits.count > 1, !a.flag("any") { throw Failure("Ambiguous control name. Inspect ui.") }
            if hits.contains(where: { $0["enabled"] as? Bool == true }) { v["waitedMs"] = Int(nowMs() - start); return v }
            try Session.pause(45)
        } while nowMs() < end
        throw Failure("Timed out waiting for a unique enabled control. Inspect before any more input.")
    }

    static func pageText(_ a: Map) throws -> Map {
        let w = try Apps.window(a), limit = a.num("limit", 32000), find = a.str("find", "")
        guard let root = page(w) else { throw Failure("Document text unavailable. Use includeText instead.") }
        // Text only, never field values: a password field contributes nothing.
        var text = "", match: Map?, nodes = 0, stack = [root]
        let attrs = [kAXRoleAttribute, kAXSubroleAttribute, kAXValueAttribute, kAXChildrenAttribute, kAXPositionAttribute, kAXSizeAttribute] as CFArray
        while let e = stack.popLast(), nodes < 12000, text.count < limit || (!find.isEmpty && match == nil) {
            nodes += 1
            if nodes & 31 == 0 { try Session.check() }
            guard let v = AX.many(e, attrs, 6), let role = v[0] as? String, v[1] as? String != "AXSecureTextField" else { continue }
            if role == "AXStaticText", let s = v[2] as? String {
                if match == nil, !find.isEmpty, s.range(of: find, options: .caseInsensitive) != nil {
                    match = ["name": s, "type": "Text"]
                    if let r = AX.frame(v[4], v[5]) { match!["bounds"] = box(r) }
                }
                if text.count < limit { text += (text.isEmpty ? "" : "\n") + s }
                continue
            }
            stack.append(contentsOf: (v[3] as? [AXUIElement] ?? []).reversed())
        }
        var out: Map = ["window": w.id, "text": String(text.prefix(limit))]
        if !find.isEmpty { out["match"] = match ?? NSNull() }
        return out
    }
}
