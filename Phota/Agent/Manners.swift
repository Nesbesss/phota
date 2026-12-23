import Foundation

/// What the frog may just do, what it has to ask first, and what it never does. Every step it wants to take comes past here,
/// whatever Claude Code itself thinks of it.
nonisolated struct Manners: Sendable {
    /// Your home folder, and the folder where the frog makes things.
    let home: String, room: String

    // MARK: Secrets

    /// Passwords, keys, and what other apps keep about you.
    private static let secretFolders = [
        ".ssh", ".gnupg", ".aws", ".azure", ".kube", ".docker", ".okta", ".config/gcloud", ".config/gh", ".password-store", ".claude", ".codex", ".netrc", ".npmrc", ".pypirc", ".pgpass", ".claude.json", ".git-credentials", ".zsh_history", ".bash_history", ".phota-release",
        "Library/Keychains", "Library/Cookies", "Library/Mail", "Library/Messages", "Library/Safari", "Library/Accounts", "Library/IdentityServices", "Library/HTTPStorages", "Library/WebKit",
        "Library/Application Support/Google", "Library/Application Support/Firefox", "Library/Application Support/Arc", "Library/Application Support/BraveSoftware", "Library/Application Support/Microsoft Edge", "Library/Application Support/Chromium",
        "Library/Application Support/1Password", "Library/Application Support/Bitwarden", "Library/Application Support/com.apple.TCC", "Library/Application Support/AddressBook", "Library/Application Support/CallHistoryDB",
        "Library/Group Containers", "Library/Containers",
    ]
    private static let secretEndings: Set<String> = ["pem", "p12", "pfx", "p8", "kdbx", "keychain", "keychain-db", "keystore", "jks", "ppk", "gpg", "asc", "ovpn", "mobileprovision", "agilekeychain", "opvault"]
    private static let secretWords = ["password", "passwort", "wachtwoord", "passwd", "passcode", "recovery code", "recovery-code", "recovery_code", "recovery phrase", "seed phrase", "seedphrase", "backup code", "backup-code", "backup_code", "private key", "private-key", "private_key", "credentials", "secrets", "id_rsa", "id_ed25519", "id_ecdsa", "wallet"]

    /// The full path, wherever it really is.
    func full(_ path: String) -> String {
        let p = path.hasPrefix("~/") || path == "~" ? home + path.dropFirst(1) : path.hasPrefix("/") ? path : room + "/" + path
        return Manners.real(p)
    }

    /// Where a path really leads, also if the end of it doesn't exist yet. A shortcut in its own room can't trick it into writing somewhere else.
    static func real(_ path: String, _ hops: Int = 0) -> String {
        var there = path, rest: [String] = []
        while there != "/", !there.isEmpty {
            if let p = realpath(there, nil) {
                defer { free(p) }
                let base = String(cString: p)
                // Dots in the part that doesn't exist can only go back up.
                var parts = base.split(separator: "/").map(String.init)
                for r in rest.reversed() where r != "." { if r == ".." { if !parts.isEmpty { parts.removeLast() } } else { parts.append(r) } }
                return "/" + parts.joined(separator: "/")
            }
            // A shortcut to something that doesn't exist: follow it.
            if let to = try? FileManager.default.destinationOfSymbolicLink(atPath: there), hops < 16 {
                let up = (there as NSString).deletingLastPathComponent
                return real(([to.hasPrefix("/") ? to : up + "/" + to] + rest.reversed()).joined(separator: "/"), hops + 1)
            }
            rest.append((there as NSString).lastPathComponent)
            there = (there as NSString).deletingLastPathComponent
        }
        return URL(filePath: path).standardizedFileURL.path
    }
    /// Where a path is in your home folder, or nil if it's somewhere else.
    func inHome(_ path: String) -> String? { let p = full(path), h = Manners.real(home); return p.hasPrefix(h + "/") ? String(p.dropFirst(h.count + 1)) : nil }

    func isSecret(_ path: String) -> Bool {
        // For the Mac, .SSH and .ssh are the same folder.
        let p = full(path).lowercased(), base = Manners.real(home).lowercased() + "/"
        return Manners.secretFolders.contains { let s = base + $0.lowercased(); return p == s || p.hasPrefix(s + "/") } || looksSecret(p)
    }

    /// Only by its name, which is a lot quicker.
    func looksSecret(_ path: String) -> Bool {
        let p = path.lowercased(), name = p[(p.lastIndex(of: "/").map(p.index(after:)) ?? p.startIndex)...]
        if [".ssh", ".gnupg", ".aws"].contains(where: { p.contains("/" + $0 + "/") || name == $0 }) || name == ".env" || name.hasPrefix(".env.") || name.hasSuffix(".env") { return true }
        if let dot = name.lastIndex(of: ".") {
            let ending = String(name[name.index(after: dot)...])
            // A small .key is a key. A big one is a Keynote presentation.
            if Manners.secretEndings.contains(ending) || (ending == "key" && Files.about(path).map { !$0.isFolder && $0.size < 20_000 } ?? true) { return true }
        }
        return Manners.secretWords.contains { name.contains($0) }
    }

    /// The places above, for the walls around the commands it runs.
    var forbidden: [String] { Manners.secretFolders.map { home + "/" + $0 } }

    private func touchesSecrets(_ command: String) -> Bool {
        let c = command.lowercased()
        if ["/.ssh", ".gnupg", "/.aws", ".netrc", "id_rsa", "id_ed25519", "keychain", "security find-", "security dump", "/.claude", ".zsh_history", ".bash_history", "library/cookies", "library/messages", "library/mail"].contains(where: c.contains) { return true }
        return c.range(of: #"(^|[\s/"'=])\.env(\.[a-z]+)?($|[\s"';|&)])"#, options: .regularExpression) != nil
    }

    static func isPicture(_ path: String) -> Bool { let e = (path as NSString).pathExtension.lowercased(); return Scan.pictures.contains(e) || Scan.videos.contains(e) }

    /// Things it made itself.
    func isInRoom(_ path: String) -> Bool { let p = full(path), r = Manners.real(room); return p == r || p.hasPrefix(r + "/") }

    // MARK: Before every step

    static let keepsOut = "That's a password, a key or something else private. You never open those. Tell the user where it is, so they can open it themselves."

    /// `given` is what you showed it yourself, and `links` are the ones it got from you or from a search.
    func judge(_ tool: String, _ input: JSON, given: Set<String>, links: Set<String>) -> Wire.Answer {
        if tool.hasPrefix("mcp__phota__") { return .go() }
        let path = input["file_path"].text ?? input["path"].text ?? input["notebook_path"].text
        switch tool {
        case "Read", "Glob", "Grep":
            if let path, isSecret(path) { return .no(Manners.keepsOut) }
            // Your photos stay on this Mac, unless you want it to look at one.
            if let path, Manners.isPicture(path), !isInRoom(path), !given.contains(full(path)) { return .ask("look at a photo") }
            if tool == "Read", let path, !isInRoom(path), Redact.hasKey(full(path)) { return .ask("read a file with a key in it") }
            return .go()
        case "Write", "Edit", "NotebookEdit":
            guard let path else { return .ask("change a file") }
            if isSecret(path) { return .no(Manners.keepsOut) }
            return isInRoom(path) ? .go() : .ask(FileManager.default.fileExists(atPath: full(path)) ? "change a file" : "make a file")
        case "Bash":
            let command = input["command"].text ?? ""
            if touchesSecrets(command) { return .no(Manners.keepsOut) }
            // Inside its walls a command can only change what's in its own room. Outside of them it could do anything.
            return input["dangerouslyDisableSandbox"].isTrue ? .ask("do something on your mac") : .go()
        case "BashOutput", "KillShell", "TaskOutput", "TaskStop": return .go()
        case "WebSearch": return .go()
        case "WebFetch":
            let link = input["url"].text ?? ""
            return links.contains(where: { Manners.isSame($0, link) }) ? .go() : .ask("open a web page")
        default: return .ask("use \(tool.lowercased())")
        }
    }

    static func isSame(_ a: String, _ b: String) -> Bool {
        func bare(_ s: String) -> String { var s = s.lowercased(); for p in ["https://", "http://", "www."] where s.hasPrefix(p) { s.removeFirst(p.count) }; while s.last == "/" { s.removeLast() }; return s }
        return bare(a) == bare(b)
    }

    /// Every link in a text.
    static func links(in text: String) -> [String] {
        guard let d = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        return d.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { $0.url?.absoluteString }.filter { $0.hasPrefix("http") }
    }
}

/// Takes numbers and keys out of a text before anyone else gets to see it.
nonisolated enum Redact {
    private static let patterns: [NSRegularExpression] = [
        #"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(-----END [A-Z ]*PRIVATE KEY-----|$)"#,
        #"\b(?:(?:sk|pk|rk)[-_]|gh[posu]_|github_pat_|xox[abprs]-|glpat-|shpat_|npm_|AKIA|AIza|ya29\.)(?=[-_A-Za-z]*\d)[-_A-Za-z0-9]{14,}"#,
        #"\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]+"#,
        #"(?i)(?<![A-Za-z])(pass(word|wort|code|phrase)?|wachtwoord|pwd|pin|secret|token|api[-_ ]?key|access[-_ ]?key|client[-_ ]?secret|auth)([-_][A-Za-z]+)*["']?\s*(:|=|\bis\b)\s*["']?\S+"#,
        #"\b[A-Z]{2}\d{2}[ ]?([A-Z0-9]{4}[ ]?){2,7}[A-Z0-9]{1,4}\b"#,
        #"\b(\d[ -]?){13,19}\b"#,
        #"\b[A-Fa-f0-9]{32,}\b"#,
    ].map { try! NSRegularExpression(pattern: $0) }

    /// Whether there's a real key in this file. Only the kinds you can't mistake for something else.
    static func hasKey(_ path: String) -> Bool {
        guard let file = FileHandle(forReadingAtPath: path), let data = try? file.read(upToCount: 400_000) else { return false }
        let text = String(decoding: data, as: UTF8.self), all = NSRange(text.startIndex..., in: text)
        return patterns[0..<3].contains { $0.firstMatch(in: text, range: all) != nil }
    }

    private static let password = try! NSRegularExpression(pattern: #"(?i)(?<![A-Za-z])(pass(word|wort|code|phrase)|wachtwoord|pwd|pin(code)?|secret)\s*(:|=|\bis\b)\s*["'“]?(?=\S*\d)\S{4,}"#)
    /// "The password is hunter2". "The password is yours to type" is fine.
    static func hasPassword(in text: String) -> Bool { password.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil }

    /// Whether there's a real key in this text.
    static func hasKey(in text: String) -> Bool { patterns[0..<3].contains { $0.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil } }

    static func clean(_ text: String) -> String {
        patterns.reduce(text) { t, p in p.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: "[hidden]") }
    }
}
