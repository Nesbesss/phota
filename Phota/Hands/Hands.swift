import Foundation
import Synchronization

/// The frog's hands: Nassimdive, a small engine that clicks and types in any app on this Mac. It runs next to Phota, for as
/// long as a job takes. Right before every click and every key it asks Phota if it may, and Phota's frog shows it.
nonisolated final class Hands: Sendable {
    enum Heard: Sendable {
        /// It wants to do this, and waits for an answer with this number.
        case may(Int, HandStep)
        /// It's looking at something, or scrolling.
        case looks(String)
        /// It clicked here.
        case hit(CGPoint)
        /// It let go. "escape" and "button" are you.
        case bye(String)
    }
    struct Trouble: Error { var words: String }

    private let process = Process(), input = Pipe(), output = Pipe()
    private let door: Int32, path: String, hear: @Sendable (Heard) -> Void
    private let line = Mutex<Int32>(-1), rest = Mutex(Data()), writing = DispatchQueue(label: "hands")
    private let calls = Mutex<(count: Int, waiting: [Int: @Sendable (JSON) -> Void], isOver: Bool)>((0, [:], false))

    // MARK: Where it is

    /// The engine, in the app itself.
    static var home: URL? {
        #if DEBUG
        if let other = UserDefaults.standard.string(forKey: "hands") { return URL(filePath: other) }
        #endif
        return Bundle.main.resourceURL.map { $0.appending(path: "Hands") }.flatMap { FileManager.default.fileExists(atPath: $0.path + "/scripts/mcp.mjs") ? $0 : nil }
    }

    /// It needs Node, version 22 or later.
    static func node() async -> URL? {
        let home = NSHomeDirectory()
        return await Task.detached { () -> URL? in
            func isNew(_ p: String) -> Bool {
                guard FileManager.default.isExecutableFile(atPath: p) else { return false }
                return Int(Files.run(p, ["--version"], seconds: 4).drop { !$0.isNumber }.prefix { $0.isNumber }) ?? 0 >= 22
            }
            if let p = [home + "/.local/bin/node", "/opt/homebrew/bin/node", "/usr/local/bin/node", home + "/.volta/bin/node", home + "/.bun/bin/node"].first(where: isNew) { return URL(filePath: p) }
            // Somewhere else? The Terminal knows.
            let line = Files.run("/bin/zsh", ["-lic", "command -v node"], seconds: 5).split(separator: "\n").last.map(String.init) ?? ""
            return line.hasPrefix("/") && isNew(line) ? URL(filePath: line) : nil
        }.value
    }

    // MARK: Starting and stopping

    init(node: URL, engine: URL, memory: URL, hear: @escaping @Sendable (Heard) -> Void) throws {
        self.hear = hear
        // A door only this app and its own helper know.
        path = NSTemporaryDirectory() + "phota-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString.prefix(6)).hands"
        door = socket(AF_UNIX, SOCK_STREAM, 0)
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        guard door >= 0, path.utf8.count < MemoryLayout.size(ofValue: a.sun_path) else { throw Trouble(words: "no line to the hands") }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let old = umask(0o077)
        let isOpen = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(door, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } } == 0 && listen(door, 1) == 0
        umask(old)
        guard isOpen else { close(door); throw Trouble(words: "no line to the hands") }

        process.executableURL = node
        process.arguments = [engine.path + "/scripts/mcp.mjs"]
        process.currentDirectoryURL = engine
        let mac = ProcessInfo.processInfo.environment
        var world = ["HOME": mac["HOME"] ?? NSHomeDirectory(), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "TMPDIR": mac["TMPDIR"] ?? NSTemporaryDirectory(), "LANG": "en_US.UTF-8"]
        world["PHOTA_PID"] = "\(ProcessInfo.processInfo.processIdentifier)"; world["PHOTA_HANDS"] = path
        // What it remembers is how the buttons of an app are called. That stays with the rest of what the frog knows.
        world["NASSIMDIVE_MEMORY_DIR"] = memory.path; world["NASSIMDIVE_PLAYBOOK_PATH"] = memory.path + "/names.json"
        // Phota says when it's over. If Phota forgets, it lets go by itself.
        world["NASSIMDIVE_IDLE_TIMEOUT_MS"] = "300000"
        process.environment = world
        process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
        signal(SIGPIPE, SIG_IGN)
        output.fileHandleForReading.readabilityHandler = { [weak self] in let d = $0.availableData; if d.isEmpty { $0.readabilityHandler = nil; self?.over() } else { self?.take(d) } }
        process.terminationHandler = { [weak self] _ in self?.over() }
        do { try process.run() } catch { close(door); unlink(path); throw Trouble(words: "the hands didn't start") }
        Thread.detachNewThread { [weak self, door] in
            // Every session of the engine has a helper of its own, one after the other.
            while true {
                let one = accept(door, nil, nil)
                guard one >= 0 else { if errno == EINTR { continue }; return }
                var user = uid_t(), group = gid_t()
                guard getpeereid(one, &user, &group) == 0, user == getuid(), let self else { close(one); continue }
                self.line.withLock { $0 = one }
                self.follow(one)
                self.line.withLock { if $0 == one { $0 = -1 } }
                close(one)
            }
        }
    }

    deinit { stop() }

    var isRunning: Bool { process.isRunning }

    /// Lets go of everything, right now.
    func stop() {
        tell(["stop": true])
        writing.async { [input] in try? input.fileHandleForWriting.close() }
        if door >= 0 { shutdown(door, SHUT_RDWR); close(door) }
        unlink(path)
        let p = process
        // It gets a moment to let go of a key it's holding.
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { if p.isRunning { p.terminate() } }
    }

    private func over() {
        let left = calls.withLock { c in c.isOver = true; defer { c.waiting = [:] }; return Array(c.waiting.values) }
        for back in left { back(["result": ["isError": true, "content": [["type": "text", "text": "The hands stopped."]]]]) }
    }

    // MARK: Asking the engine

    /// `arguments` is a line of JSON. The answer is what the engine said, and maybe a picture.
    func call(_ arguments: String) async -> (words: String, picture: Data?, isError: Bool) {
        let r: JSON = await withCheckedContinuation { c in
            let id = calls.withLock { s -> Int? in
                guard !s.isOver else { return nil }
                s.count += 1
                s.waiting[s.count] = { c.resume(returning: $0) }
                return s.count
            }
            guard let id else { return c.resume(returning: ["result": ["isError": true, "content": [["type": "text", "text": "The hands stopped."]]]]) }
            let line = #"{"jsonrpc":"2.0","id":\#(id),"method":"tools/call","params":{"name":"desktop","arguments":\#(arguments)}}"# + "\n"
            writing.async { [input] in try? input.fileHandleForWriting.write(contentsOf: Data(line.utf8)) }
        }
        let all = r["result"]["content"].list
        let picture = all.first { $0["type"].text == "image" }?["data"].text.flatMap { Data(base64Encoded: $0) }
        return (all.compactMap { $0["text"].text }.joined(separator: "\n"), picture, r["result"]["isError"].isTrue || r["error"] != .null)
    }

    private func take(_ data: Data) {
        let lines = rest.withLock { rest -> [Data] in
            rest += data
            guard let last = rest.lastIndex(of: 10) else { return [] }
            defer { rest = Data(rest[(last + 1)...]) }
            return rest[..<last].split(separator: 10).map { Data($0) }
        }
        for l in lines {
            guard let m = try? JSONDecoder().decode(JSON.self, from: l), let id = m["id"].number else { continue }
            calls.withLock { $0.waiting.removeValue(forKey: Int(id)) }?(m)
        }
    }

    // MARK: The line with the helper

    private func follow(_ one: Int32) {
        var rest = Data(), part = [UInt8](repeating: 0, count: 8192)
        while true {
            let n = read(one, &part, part.count)
            if n < 0, errno == EINTR { continue }
            if n <= 0 { return }
            rest.append(contentsOf: part[0..<n])
            while let end = rest.firstIndex(of: 10) {
                let l = Data(rest[rest.startIndex..<end])
                rest = Data(rest[(end + 1)...])
                guard let m = try? JSONDecoder().decode(JSON.self, from: l) else { continue }
                switch m["is"].text {
                case "may": hear(.may(Int(m["n"].number ?? 0), HandStep(m)))
                case "looks": hear(.looks(m["op"].text ?? ""))
                case "hit": let p = m["at"].list.compactMap(\.number); if p.count == 2 { hear(.hit(CGPoint(x: p[0], y: p[1]))) }
                case "bye": hear(.bye(m["why"].text ?? ""))
                default: break
                }
            }
        }
    }

    private func tell(_ m: JSON) {
        let data = m.data + [10]
        line.withLock { l in guard l >= 0 else { return }; _ = data.withUnsafeBytes { write(l, $0.baseAddress!, $0.count) } }
    }

    /// Go, or why not.
    func answer(_ n: Int, no: String? = nil) { tell(no.map { ["n": .number(Double(n)), "no": .text($0)] } ?? ["n": .number(Double(n))]) }
    /// Where the stop sign hangs, so the frog doesn't press it by accident.
    func keepOff(_ r: CGRect) { tell(["sign": .list([r.minX, r.minY, r.width, r.height].map { .number(Double($0)) })]) }
    /// You pressed stop.
    func halt() { tell(["stop": true]) }
}

/// One thing the frog does with its hands: the steps, the way Claude wrote them, on their way to the engine.
nonisolated struct HandPlan {
    /// A few words about what it's doing.
    var say = ""
    var isDone = false, isOver = false
    /// What it fills in, so you can see that when it asks if it may send it.
    var written: [(name: String, value: String)] = []
    var links: [String] = [], files: [String] = []
    private var body = "", resume: String?, replace: String?

    struct Trouble: Error { var words: String }

    init(_ i: JSON) throws(Trouble) {
        say = (i["say"].text ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: ".")))
        isDone = i["done"].isTrue; isOver = i["stop"].isTrue
        if isOver { return }
        if let r = i["resume"].text {
            resume = r
            if i["replace"] != .null { replace = try step(i["replace"]) }
            return
        }
        var parts: [String] = []
        for (mine, theirs) in [("window", "window"), ("title", "titlePattern"), ("scope", "scope"), ("fresh", "fresh"), ("text", "includeText"), ("filter", "filter"), ("shot", "shot"), ("ms", "ms")] where i[mine] != .null && i[mine] != .bool(false) && i[mine] != .text("") { parts.append("\"\(theirs)\":\(i[mine].line)") }
        let steps = i["steps"].list
        guard steps.count <= 40 else { throw Trouble(words: "At most 40 steps in one go.") }
        if !steps.isEmpty { var all: [String] = []; for s in steps { all.append(try step(s)) }; parts.append("\"steps\":[" + all.joined(separator: ",") + "]") }
        body = "{" + parts.joined(separator: ",") + "}"
    }

    /// One step as a line. The fields of a form stay in the order they were written, so the frog goes from the top down.
    private mutating func step(_ s: JSON) throws(Trouble) -> String {
        let op = s["op"].text ?? ""
        guard HandRules.steps.contains(op) else { throw Trouble(words: "There's no step \"\(op)\". Use one of: \(HandRules.steps.sorted().joined(separator: ", ")).") }
        if op == "navigate" { links.append(s["url"].text ?? "") }
        if op == "filePick" { files.append(s["path"].text ?? "") }
        if op == "fill" || op == "type" || op == "paste" { written.append((s["target"].text ?? "", s["value"].text ?? s["text"].text ?? "")) }
        if op == "select" { written.append((s["target"].text ?? "", s["option"].text ?? "")) }
        guard op == "fillForm" else { return s.line }
        var fields: [(String, JSON)] = s["fields"].list.map { ($0["name"].text ?? "", $0["value"]) }
        if fields.isEmpty { fields = s["fields"].object.sorted { $0.key < $1.key }.map { ($0.key, $0.value) } }
        guard !fields.isEmpty, fields.allSatisfy({ !$0.0.isEmpty }) else { throw Trouble(words: "fillForm needs fields, like [{\"name\":\"City\",\"value\":\"Lisbon\"}].") }
        for (name, value) in fields { written.append((name, value.text ?? (value.isTrue ? "yes" : value == .bool(false) ? "no" : value.line))) }
        // Numbers are written, like everything else.
        return "{\"op\":\"fillForm\",\"fields\":{" + fields.map { JSON.text($0.0).line + ":" + ($0.1.number == nil ? $0.1.line : JSON.text($0.1.line).line) }.joined(separator: ",") + "}}"
    }

    /// For the engine. `again` goes on where it stopped to ask you something.
    func line(session: String?, again: String? = nil) -> String {
        var p = ["\"command\":\"macro\""]
        if let session { p.append("\"session\":\(JSON.text(session).line)") }
        p.append("\"finishOnSuccess\":\(isDone)")
        if let r = again ?? resume { p.append("\"resume\":\(JSON.text(r).line)"); if again == nil, let replace { p.append("\"replace\":\(replace)") } } else { p.append("\"macro\":\(body)") }
        return "{" + p.joined(separator: ",") + "}"
    }
}

/// What the engine answered.
nonisolated struct HandReply {
    var session: String?, resume: String?, isFine = false, stepsDone = 0, stopped: String?, problem = ""
    /// The same, for the frog.
    var words = ""

    init(_ text: String) {
        guard text.hasPrefix("@w") else {
            // Something went wrong before there was a window to talk about.
            let m = (try? JSONDecoder().decode(JSON.self, from: Data(text.utf8))) ?? .null
            session = m["session"].text; stopped = m["stopped"].text; problem = m["error"].text ?? ""; isFine = m["ok"].isTrue
            words = m == .null ? text : [problem, m["hint"].text ?? "", m["errors"] == .null ? "" : m["errors"].line, stopped.map { "stopped: " + $0 } ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
            if words.isEmpty { words = text }
            return
        }
        var lines = text.components(separatedBy: "\n")
        // The name of a window comes first, in quotes, and it can say anything.
        let head = lines[0], quote = head.firstIndex(of: "\"") ?? head.endIndex
        var end = quote, isSlash = false
        if quote < head.endIndex { end = head.index(after: quote); while end < head.endIndex, isSlash || head[end] != "\"" { isSlash = !isSlash && head[end] == "\\"; end = head.index(after: end) }; if end < head.endIndex { end = head.index(after: end) } }
        var tail = String(head[end...])
        func take(_ key: String) -> String? {
            guard let r = tail.range(of: " " + key + "=") else { return nil }
            return tail[r.upperBound...].prefix { $0 != " " }.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        session = take("session"); resume = take("resume"); isFine = take("ok") == "1"; stepsDone = take("steps").flatMap(Int.init) ?? 0; stopped = take("stopped")
        if let session { tail = tail.replacingOccurrences(of: " session=\"\(session)\"", with: "") }
        lines[0] = head[..<end] + tail
        problem = lines.first { $0.hasPrefix("! ") }.map { String($0.dropFirst(2)) } ?? ""
        words = lines.filter { !$0.hasPrefix("@timing") && !$0.hasPrefix("instruction ") }.joined(separator: "\n")
    }
}
