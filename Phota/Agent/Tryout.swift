#if DEBUG
import AppKit

/// Talks to the frog without a window, to see what it does:
///   Phota -agent "who am i?;make me a page" -home /a/pretend/home -say yes
enum Tryout {
    static func run(_ words: String) {
        let froggy = Froggy(), start = Date()
        var rest = words.split(separator: ";").map(String.init), said = ""
        // "@questions.txt" for longer ones, with === in between.
        if words.hasPrefix("@"), let all = try? String(contentsOfFile: String(words.dropFirst()), encoding: .utf8) { rest = all.components(separatedBy: "\n===\n") }
        func log(_ s: String) { print(String(format: "%6.2f ", Date().timeIntervalSince(start)) + s); fflush(stdout) }
        func next() {
            guard !rest.isEmpty else { froggy.stop(); Thread.sleep(forTimeInterval: 0.05); exit(0) }
            let q = rest.removeFirst()
            log(">>> " + q)
            if q == "learn" { froggy.learner.onChange = { log("learner: \(froggy.learner.state)"); if froggy.learner.state == .resting { let p = froggy.learner.progress; log("done \(p)"); if p.done == p.all || UserDefaults.standard.bool(forKey: "once") { print(froggy.notebook.words); next() } } }; return froggy.learner.start() }
            // How long the first look around takes. Only numbers, no names.
            if q == "census" { Task { let m = await Census(files: froggy.files).take(); log("census: \(m.count) files, \(m.projects.count) projects, \(m.words.count) letters"); if UserDefaults.standard.bool(forKey: "words") { print(m.words) }; next() }; return }
            // "stop 3 count to a hundred" changes its mind after 3 seconds.
            let parts = q.split(separator: " ", maxSplits: 2)
            if parts.count == 3, parts[0] == "stop", let after = Double(parts[1]) { froggy.ask(String(parts[2])); DispatchQueue.main.asyncAfter(deadline: .now() + after) { log("stop!"); froggy.interrupt() }; return }
            froggy.ask(q)
        }
        if UserDefaults.standard.string(forKey: "say") != "never" { froggy.notebook.sayYes() }
        froggy.notebook.onChange = { if let n = $0 { log("note [\(n.page.rawValue)] \(n.text)") } }
        froggy.onWords = { said += $0 }
        froggy.onDoing = { if $1 != "" || $0 != .thinking { log("  \($0): \($1)") } }
        froggy.onRequest = { let r = froggy.requests[0]; log("CARD \(r.title) | \(r.words) | \(r.detail.prefix(200))"); let yes = UserDefaults.standard.string(forKey: "say") != "no"; DispatchQueue.main.async { froggy.decide(yes) } }
        froggy.onTool = { name, input in 
            log("  TOOL \(name) \(input.line)")
            // It really learns tricks here too, but only in the pretend home.
            if name == "learn_trick" {
                do {
                    let old = input["replaces"].number.map { Int($0) }, t = try Trick(input, id: old ?? froggy.tricks.nextID)
                    froggy.tricks.add(t, replacing: old)
                    print("LEARNED \(t.id) \"\(t.name)\"\n\(t.steps.map { "  - " + $0 }.joined(separator: "\n"))\n  asks: \(t.asks)\n  links: \(t.links)\n  how: \(t.how)")
                    return .said("Learned, as number \(t.id). From now on they only have to say \"\(t.name)\". Below your words they see the name, what it does step by step, and buttons to try it or to forget it. So one or two short lines from you are enough.")
                } catch let e as Trick.Trouble { log("  WRONG \(e.words)"); return .no("That trick isn't right yet:\n" + e.words) } catch { return .no("no") }
            }
            if name == "do_trick" { return froggy.tricks.trick(Int(input["number"].number ?? 0)).map { .said($0.recipe) } ?? .no("There's no trick with that number.") }
            return .said("ok")
        }
        froggy.onDone = { log(said.trimmingCharacters(in: .whitespacesAndNewlines) + ($0.map { " TROUBLE \($0)" } ?? "")); said = ""; next() }
        DispatchQueue.main.asyncAfter(deadline: .now() + max(95, UserDefaults.standard.double(forKey: "most"))) { log("too long"); froggy.stop(); exit(1) }
        next()
    }
}
#endif
