#if DEBUG
import AppKit

/// A pretend web page with a form on it, for films and tests. Nothing on the real screen moves.
final class PretendPage {
    static let shared = PretendPage()
    struct Thing { var name: String, role: String, frame: CGRect, value = "", isOn = false }
    private(set) var things: [Thing] = [], isSent = false, changes = 0, hot: Int?
    /// "-page hours" is a page where you fill in your hours every friday.
    let isHours = UserDefaults.standard.string(forKey: "page") == "hours"
    var title: String { isHours ? "My hours" : "Casa da Ribeira" }
    private let week = Calendar(identifier: .iso8601).component(.weekOfYear, from: .now)
    var address: String { isHours ? "hours.example/week/\(week)" : "casadaribeira.example/book" }
    var thanks: String { isHours ? "Thank you! Week \(week) is sent." : "See you in Porto! Your room is booked." }
    var isOpen = false
    func clear() { for i in things.indices { things[i].value = things[i].role == "ComboBox" ? "Choose one" : ""; things[i].isOn = false }; isSent = false; hot = nil; changes += 1 }

    func place(in w: CGRect) {
        guard things.isEmpty else { return }
        let x = w.minX + 90, y = w.minY + 176, half = (w.width - 220) / 2
        func at(_ dx: Double, _ row: Double, _ width: Double, _ height: Double = 42) -> CGRect { CGRect(x: x + dx, y: y + row * 84, width: width, height: height) }
        if isHours {
            let day = (2 * half + 40 - 4 * 16) / 5
            things = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday"].enumerated().map { Thing(name: $1, role: "Edit", frame: at(Double($0) * (day + 16), 0, day)) } + [
                Thing(name: "Project", role: "ComboBox", frame: at(0, 1, half), value: "Choose one"), Thing(name: "Note", role: "Edit", frame: at(0, 2, 2 * half + 40, 74)), Thing(name: "Send", role: "Button", frame: at(2 * half + 40 - 130, 3.45, 130, 48)),
            ]
            return
        }
        things = [
            Thing(name: "Name", role: "Edit", frame: at(0, 0, half)), Thing(name: "Email", role: "Edit", frame: at(half + 40, 0, half)),
            Thing(name: "Arrive", role: "Edit", frame: at(0, 1, half)), Thing(name: "Nights", role: "ComboBox", frame: at(half + 40, 1, half), value: "2 nights"),
            Thing(name: "Room", role: "RadioButton", frame: at(0, 2, half), value: "Room with a view of the river"), Thing(name: "Breakfast", role: "CheckBox", frame: at(half + 40, 2, half)),
            Thing(name: "Password", role: "Edit", frame: .zero),
            Thing(name: "Wishes", role: "Edit", frame: at(0, 3, 2 * half + 40, 74)), Thing(name: "Book now", role: "Button", frame: at(2 * half + 40 - 170, 4.45, 170, 48)),
        ]
    }

    func index(_ name: String) -> Int? { things.firstIndex { $0.name.lowercased() == name.lowercased() } }
    func set(_ i: Int, _ value: String) { things[i].value = value; hot = i; changes += 1 }
    func turn(_ i: Int, _ isOn: Bool) { things[i].isOn = isOn; hot = i; changes += 1 }
    func send() { isSent = true; changes += 1 }

    /// The way the engine writes down a page.
    var rows: String {
        if isSent { return "1 t \"\(thanks)\"" }
        let letters = ["Edit": "e", "ComboBox": "o", "RadioButton": "r", "CheckBox": "c", "Button": "b"]
        return things.enumerated().filter { !$0.element.frame.isEmpty }.map { "\($0.offset + 1) \(letters[$0.element.role] ?? "t") \"\($0.element.name)\"" + ($0.element.role == "CheckBox" ? $0.element.isOn ? " on" : " off" : $0.element.value.isEmpty ? "" : " =\"\($0.element.value)\"") }.joined(separator: "\n")
    }
}

/// Pretend hands on that page. They ask before every step, just like the real ones.
nonisolated final class PretendHands: Handy {
    private let hear: @Sendable (Hands.Heard) -> Void
    @MainActor private var waiting: [Int: CheckedContinuation<String?, Never>] = [:]
    @MainActor private var count = 0, isOver = false, left: [String: [JSON]] = [:]

    init(_ hear: @escaping @Sendable (Hands.Heard) -> Void) { self.hear = hear }

    func answer(_ n: Int, no: String?) { Task { @MainActor in waiting.removeValue(forKey: n)?.resume(returning: no) } }
    func keepOff(_ r: CGRect) {}
    func halt() { stop() }
    func stop() { Task { @MainActor in isOver = true; for (_, w) in waiting { w.resume(returning: "stopped") }; waiting = [:] } }

    @MainActor private func ask(_ op: String, _ t: PretendPage.Thing?, _ more: [String: JSON] = [:]) async -> String? {
        count += 1
        let n = count
        var m: [String: JSON] = ["op": .text(op), "app": "com.apple.Safari", "called": "Browser", "title": .text(PretendPage.shared.title)]
        if let t { m["role"] = .text(t.role); m["name"] = .text(t.name); m["secret"] = .bool(t.name == "Password"); m["empty"] = .bool(t.value.isEmpty); m["box"] = .list([t.frame.minX, t.frame.minY, t.frame.width, t.frame.height].map { .number($0) }); m["at"] = .list([.number(t.frame.midX), .number(t.frame.midY)]) }
        m.merge(more) { $1 }
        let step = HandStep(.object(m))
        return await withCheckedContinuation { waiting[n] = $0; hear(.may(n, step)) }
    }

    func call(_ arguments: String) async -> (words: String, picture: Data?, isError: Bool) { await run(arguments) }

    @MainActor private func run(_ arguments: String) async -> (words: String, picture: Data?, isError: Bool) {
        let m = (try? JSONDecoder().decode(JSON.self, from: Data(arguments.utf8))) ?? .null, page = PretendPage.shared
        page.isOpen = true
        var steps = m["macro"]["steps"].list, done = 0, problem: String?
        if let r = m["resume"].text { guard let l = left.removeValue(forKey: r) else { return (#"{"ok":false,"session":"p1","error":"That resume was used already."}"#, nil, true) }; steps = l }
        // A form is a step for every field.
        steps = steps.flatMap { s -> [JSON] in s["op"].text == "fillForm" ? s["fields"].object.sorted { page.index($0.key) ?? 99 < page.index($1.key) ?? 99 }.map { ["op": "fill", "target": .text($0.key), "value": $0.value] } : [s] }
        try? await Task.sleep(for: .milliseconds(120))
        if steps.isEmpty { _ = await ask("look", nil); hear(.looks("see")); try? await Task.sleep(for: .milliseconds(500)) }
        for (k, s) in steps.enumerated() {
            guard !isOver else { return (#"{"ok":false,"session":"p1","stopped":"escape","error":"Stopped by the user."}"#, nil, true) }
            let op = s["op"].text ?? "", name = s["target"].text ?? s["trigger"].text ?? ""
            if op == "assert" || op == "wait" || op == "waitFor" { hear(.looks("see")); try? await Task.sleep(for: .milliseconds(200)); done += 1; continue }
            if op == "scroll" { hear(.looks("scroll")); try? await Task.sleep(for: .milliseconds(500)); done += 1; continue }
            if op == "key" { problem = await ask("key", nil, ["keys": s["keys"]]); if problem == nil { done += 1; continue } } else if let i = page.index(name) {
                let t = page.things[i]
                switch t.role {
                case "Edit": problem = await ask("setValue", t); if problem == nil { page.set(i, s["value"].text ?? "") }
                case "ComboBox": problem = await ask("selectItem", t, ["option": .text(s["option"].text ?? s["value"].text ?? "")]); if problem == nil { page.set(i, s["option"].text ?? s["value"].text ?? "") }
                case "CheckBox", "RadioButton": problem = await ask("click", t); if problem == nil { page.turn(i, !(s["value"] == .bool(false) || s["desired"] == .bool(false))); hear(.hit(CGPoint(x: t.frame.midX, y: t.frame.midY))) }
                default: problem = await ask("click", t); if problem == nil { page.send(); hear(.hit(CGPoint(x: t.frame.midX, y: t.frame.midY))) }
                }
            } else { problem = "There is no \"\(name)\"." }
            if let problem {
                guard !isOver else { return (#"{"ok":false,"session":"p1","stopped":"escape","error":"Stopped by the user."}"#, nil, true) }
                let id = "r\(count)"
                if done > 0 { left[id] = Array(steps[k...]) }
                return ("@w10 \"\(page.title)\" session=\"p1\" ok=0 steps=\(done)\(done > 0 ? " resume=\(id)" : "") failedAt=\(k)\n! \(problem)\n\(page.rows)", nil, true)
            }
            done += 1
            try? await Task.sleep(for: .milliseconds(60))
        }
        return ("@w10 \"\(page.title)\" session=\"p1\" ok=1 steps=\(done)\n\(page.rows)", nil, false)
    }
}
#endif
