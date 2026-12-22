import CoreGraphics
import Foundation

/// One thing the frog saw you do while you showed it something.
nonisolated struct Sight: Equatable, Sendable {
    enum Kind: String, Sendable { case app, page, click, double, right, choose, fill, turn, key, copy, drag, secret }
    var kind: Kind
    var app = "", window = "", page = ""
    /// What kind of thing it is, what it's called, and what you put in it or where you dropped it.
    var role = "", name = "", value = ""
    /// Where it is on the screen, from the top left of your first one.
    var at: CGPoint?
    /// Seconds since you started.
    var time = 0.0

    private static func short(_ s: String, _ n: Int) -> String { s.count > n ? s.prefix(n - 2).trimmingCharacters(in: .whitespaces) + "..." : s }
    /// A page without what's behind the question mark, for you to read.
    private static func place(_ link: String) -> String {
        guard let u = URL(string: link), let host = u.host() else { return short(link, 50) }
        let path = u.path() == "/" ? "" : u.path().removingPercentEncoding ?? u.path()
        return short((host.hasPrefix("www.") ? String(host.dropFirst(4)) : host) + path, 52)
    }

    /// The way the frog says it.
    var words: String {
        let n = Sight.short(name.lowercased(), 44), v = Sight.short(value.replacingOccurrences(of: "\n", with: " "), 60)
        switch kind {
        case .app: return "went to \(app.lowercased())"
        case .page: return "opened \(Sight.place(page))"
        case .click: return n.isEmpty ? "clicked somewhere in \(app.lowercased())" : ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(role) ? "clicked in \(n)" : "clicked \(n)"
        case .double: return "double clicked \(n.isEmpty ? "somewhere in " + app.lowercased() : n)"
        case .right: return "right clicked \(n.isEmpty ? "somewhere in " + app.lowercased() : n)"
        case .choose: return "chose \(n)"
        case .fill: return n.isEmpty ? "typed \"\(v)\"" : "filled in \(n): \(v)"
        case .turn: return "\(value == "on" ? "switched on" : "switched off") \(n)"
        case .key: return "pressed \(value)"
        case .copy: return v.isEmpty ? "copied something" : "copied \"\(v)\""
        case .drag: return "dragged \(n.isEmpty ? "something" : n)" + (value.isEmpty ? "" : " to \(v.lowercased())")
        case .secret: return "something private in \(name.isEmpty ? app.lowercased() : n). i didn't look"
        }
    }

    /// A few of them, for the label under the frog while you're still busy.
    var brief: String { Sight.short(words, 40) }

    private static let roles = ["AXButton": "button", "AXLink": "link", "AXCheckBox": "checkbox", "AXRadioButton": "radio button", "AXPopUpButton": "menu button", "AXMenuButton": "menu button", "AXMenuItem": "menu item", "AXMenuBarItem": "menu", "AXTextField": "field", "AXSearchField": "search field", "AXTextArea": "text box", "AXComboBox": "combo box", "AXTabButton": "tab", "AXRow": "row", "AXCell": "cell", "AXImage": "image", "AXStaticText": "text", "AXDisclosureTriangle": "triangle", "AXSlider": "slider", "AXSwitch": "switch"]

    /// Everything it knows about it, for Claude.
    var line: String {
        let what = Sight.roles[role].map { $0 + " " } ?? "", n = "\"\(name)\""
        let did = switch kind {
        case .app: "switched to the app \(app)"
        case .page: "the page is now \(page)"
        case .click: name.isEmpty ? "clicked something without a name" : "clicked \(what)\(n)"
        case .double: "double clicked \(what)\(n)"
        case .right: "right clicked \(what)\(n)"
        case .choose: "chose \(n)" + (value.isEmpty ? "" : " from the menu \(value)")
        case .fill: "filled in \(what)\(name.isEmpty ? "without a name" : n) with: \(value)"
        case .turn: "turned \(value) \(what)\(n)"
        case .key: "pressed \(value)" + (name.isEmpty ? "" : " in \(what)\(n)")
        case .copy: value.isEmpty ? "copied something" : "copied: \(value)"
        case .drag: "dragged \(what)\(n)" + (value.isEmpty ? "" : " to \"\(value)\"")
        case .secret: "did something private here (a password, a code, or an app for those). You didn't see it, and that part is always theirs"
        }
        return kind == .app ? did : "in \(app)" + (window.isEmpty ? "" : ", window \"\(Sight.short(window, 70))\"") + ": " + did
    }

    /// A link without the parts that are only for you: keys, sessions and where you came from.
    static func clean(_ link: String) -> String {
        guard var c = URLComponents(string: link), let s = c.scheme?.lowercased(), ["http", "https"].contains(s) else { return "" }
        c.user = nil; c.password = nil
        // The part after the # can be the page itself, but a long one is more likely a key.
        if let f = c.fragment, f.count > 60 || f.contains("token") { c.fragment = nil }
        if let q = c.queryItems {
            let kept = q.filter { i in
                let v = i.value ?? "", k = i.name.lowercased()
                return v.count <= 40 && !["token", "key", "auth", "session", "sid", "sig", "code", "secret", "password", "utm", "fbclid", "gclid", "ei", "ved"].contains { k.hasPrefix($0) }
            }
            c.queryItems = kept.isEmpty ? nil : kept
        }
        return c.url?.absoluteString ?? ""
    }
}

/// What the frog has seen so far. It leaves out what's said twice.
struct Seen {
    private(set) var all: [(id: Int, sight: Sight)] = []
    private var next = 1
    static let most = 80
    var isFull: Bool { all.count >= Seen.most }
    var isEmpty: Bool { all.isEmpty }

    /// Nil if it adds nothing.
    mutating func add(_ s: Sight) -> Int? {
        // Where you filled something in comes before the click that took you out of it.
        let place = all.lastIndex { $0.sight.time <= s.time }.map { $0 + 1 } ?? 0
        let last = place > 0 ? all[place - 1].sight : nil
        switch s.kind {
        case .app:
            if self.last(where: .app)?.app == s.app { return nil }
            // Two in a row: you were only looking for the right one.
            if let last, last.kind == .app { all.remove(at: place - 1); if self.last(where: .app)?.app == s.app { return nil }; return put(s, at: place - 1) }
        case .page:
            if self.last(where: .page)?.page == s.page { return nil }
            // It went on by itself, or you clicked through right away.
            if let last, last.kind == .page, s.time - last.time < 2.5 { return change(place - 1, s) }
        case .fill:
            // You came back to the same box.
            if let n = all.lastIndex(where: { $0.sight.kind == .fill && $0.sight.name == s.name && $0.sight.app == s.app && $0.sight.window == s.window && !s.name.isEmpty }), all[n...].allSatisfy({ [.fill, .click].contains($0.sight.kind) }) { return change(n, s) }
            // That click was only to get in there.
            if let last, last.kind == .click, last.name == s.name, ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(last.role) { return change(place - 1, s) }
        case .choose:
            // That click was only to open the menu.
            if let last, last.kind == .click, last.app == s.app, ["AXPopUpButton", "AXMenuButton", "AXMenuBarItem"].contains(last.role) { return change(place - 1, s) }
            // You changed your mind.
            if let last, last.kind == .choose, !s.value.isEmpty, last.value == s.value, last.role == "AXPopUpButton" || s.role == "AXPopUpButton", last.app == s.app, last.window == s.window || last.window.isEmpty || s.window.isEmpty { return change(place - 1, s) }
        case .double:
            if let last, last.kind == .click, last.name == s.name, s.time - last.time < 1 { return change(place - 1, s) }
        case .secret:
            if let last, last.kind == .secret, last.app == s.app { return nil }
        case .key, .copy:
            if let last, last == Sight(kind: s.kind, app: s.app, window: s.window, page: s.page, role: s.role, name: s.name, value: s.value, at: last.at, time: last.time), s.time - last.time < 0.4 { return nil }
        default: break
        }
        return put(s, at: place)
    }

    private func last(where k: Sight.Kind) -> Sight? { all.last { $0.sight.kind == k }?.sight }
    private mutating func put(_ s: Sight, at n: Int) -> Int { all.insert((next, s), at: n); next += 1; return next - 1 }
    private mutating func change(_ n: Int, _ s: Sight) -> Int { all[n].sight = s; return all[n].id }

    mutating func forget(_ id: Int) { all.removeAll { $0.id == id } }

    /// For Claude, from the first to the last.
    var told: String { all.enumerated().map { "\($0.offset + 1). \($0.element.sight.line)" }.joined(separator: "\n") }
}
