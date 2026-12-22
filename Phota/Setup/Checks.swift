import AppKit

/// What is in place already, and what still needs you. It only looks: macOS and Claude Code do the asking themselves.
final class Checks {
    enum Need: String, CaseIterable {
        /// The program it thinks with, and your own login for it. Then your voice, your mouse and keyboard, your screen,
        /// and starting together with your Mac.
        case claude, login, ears, hands, eyes, along
    }
    private(set) var on: Set<Need> = []
    func has(_ n: Need) -> Bool { on.contains(n) }
    var canThink: Bool { has(.claude) && has(.login) }

    #if DEBUG
    /// A test never looks at your own Mac, and never asks it anything. "-have claude,login" is what's there.
    static var pretend: Set<Need>? = {
        let o = UserDefaults.standard
        guard o.string(forKey: "home") != nil || o.string(forKey: "film") != nil else { return nil }
        return Set((o.string(forKey: "have") ?? "").split(separator: ",").compactMap { Need(rawValue: String($0)) })
    }()
    static var isPretending: Bool { pretend != nil }
    #else
    static let isPretending = false
    #endif

    /// Looks again. Gives back what's new.
    func look(for needs: [Need]) async -> Set<Need> {
        var now = on
        for n in needs { if await isOn(n) { now.insert(n) } else { now.remove(n) } }
        defer { on = now }
        return now.subtracting(on)
    }

    private func isOn(_ n: Need) async -> Bool {
        #if DEBUG
        if let p = Checks.pretend { return p.contains(n) }
        #endif
        switch n {
        case .claude: return await Froggy.program() != nil
        case .login:
            guard let program = await Froggy.program()?.path else { return false }
            // It says a lot more than this, and none of that is for the frog.
            let words = await Task.detached { Files.run(program, ["auth", "status", "--json"], seconds: 8) }.value
            return (try? JSONDecoder().decode(JSON.self, from: Data(words.utf8)))?["loggedIn"].isTrue ?? false
        case .ears: return Ears.isAllowed == true
        case .hands: return Typist.mayType
        case .eyes: return Look.mayLook
        case .along: return Login.isOn
        }
    }

    /// The first time macOS has a question of its own, with a button to the right page. After that, straight to the page.
    func ask(for n: Need) {
        guard !Checks.isPretending else { return }
        let key = "asked for " + n.rawValue, isFirst = !Kept.store.bool(forKey: key)
        Kept.store.set(true, forKey: key)
        switch n {
        case .hands: isFirst ? Typist.ask() : Checks.settings("Privacy_Accessibility")
        case .eyes: isFirst ? Look.ask() : Checks.settings("Privacy_ScreenCapture")
        case .ears: if Ears.isAllowed == false { Checks.settings("Privacy_Microphone") } else { Task { _ = await Ears.ask() } }
        case .claude, .login, .along: break
        }
    }

    static func settings(_ page: String) {
        guard !isPretending, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + page) else { return }
        NSWorkspace.shared.open(url)
    }

    /// Some things only count after a fresh start. It closes, and opens again right where you were.
    static func reopen() {
        guard !isPretending else { return }
        let p = Process()
        p.executableURL = URL(filePath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.1; done; open \"$2\"", "reopen", "\(ProcessInfo.processInfo.processIdentifier)", Bundle.main.bundlePath]
        guard (try? p.run()) != nil else { return }
        NSApp.terminate(nil)
    }
}
