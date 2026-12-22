import Foundation
import Synchronization

/// The line to Claude Code: the `claude` program that's on this Mac, running next to Phota with your own login. It says
/// things in lines of JSON, and asks before it does something. Phota never sees your login.
nonisolated final class Wire: Sendable {
    enum Heard: Sendable {
        /// A bit more of the answer, or a new part of it.
        case text(String), newPart
        case thinking
        /// It's writing down what it's going to use. The input is still half a sentence.
        case starts(name: String, input: String)
        /// It's going to use something, and what came out of it.
        case uses(id: String, name: String, input: JSON), used(id: String, isError: Bool, text: String)
        case done(isError: Bool, text: String)
        /// How much of your Claude limits is gone, 0 to 1, and whether that's all of it.
        case limit(used: Double, isOut: Bool, until: Date?)
        case ended(problem: String)
    }
    /// What it asks Phota. Everything it asks has to get an answer.
    enum Question: Sendable {
        /// Before it does anything at all, and when Claude Code wants a yes from you.
        case before(tool: String, input: JSON), may(tool: String, input: JSON, why: String)
        /// It uses one of the frog's own tools.
        case tool(name: String, input: JSON)
    }
    enum Answer: Sendable {
        case go(JSON? = nil), ask(String), no(String)
        /// What a tool has to say.
        case said(String, isError: Bool = false), sees(Data, String, note: String = "")
    }

    /// One of the frog's own tools.
    struct Tool: Sendable { var name: String, about: String, needs: [String: String], maybe: [String: String] = [:]
        /// If it needs more than a few words.
        var schema: JSON?
    }

    private let process = Process(), input = Pipe(), output = Pipe(), errors = Pipe()
    private let tools: [Tool], hear: @Sendable (Heard) -> Void, answer: @Sendable (Question) async -> Answer
    private let rest = Mutex(Data()), problems = Mutex(Data()), writing = DispatchQueue(label: "wire")
    private let coming = Mutex((name: "", input: "", told: 0))

    init(program: URL, arguments: [String], folder: URL, tools: [Tool], hear: @escaping @Sendable (Heard) -> Void, answer: @escaping @Sendable (Question) async -> Answer) throws {
        self.tools = tools; self.hear = hear; self.answer = answer
        process.executableURL = program
        process.arguments = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--include-partial-messages", "--verbose",
                             "--strict-mcp-config", "--mcp-config", #"{"mcpServers":{"phota":{"type":"sdk","name":"phota"}}}"#, "--setting-sources", "", "--permission-mode", "manual"] + arguments
        process.currentDirectoryURL = folder
        // Opened from the Finder, an app knows few places where programs live.
        var world = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("CLAUDE") || $0.key == "CLAUDE_CONFIG_DIR" }
        world["PATH"] = ([program.deletingLastPathComponent().path, "/opt/homebrew/bin", "/usr/local/bin"] + [world["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"]).joined(separator: ":")
        process.environment = world
        process.standardInput = input; process.standardOutput = output; process.standardError = errors
        // If it stops while Phota is still talking, that's not a reason to stop Phota too.
        signal(SIGPIPE, SIG_IGN)
        output.fileHandleForReading.readabilityHandler = { [weak self] in let d = $0.availableData; if d.isEmpty { $0.readabilityHandler = nil } else { self?.take(d) } }
        errors.fileHandleForReading.readabilityHandler = { [weak self] in let d = $0.availableData; if d.isEmpty { $0.readabilityHandler = nil } else { self?.problems.withLock { $0 += d.prefix(4000) } } }
        process.terminationHandler = { [weak self] p in
            guard let self else { return }
            let words = String(decoding: problems.withLock { $0 }, as: UTF8.self)
            hear(.ended(problem: p.terminationReason == .exit && p.terminationStatus == 0 ? "" : words.isEmpty ? "" : words))
        }
        try process.run()
        // It shows every step to Phota first, and may not go on if it hears nothing back.
        send(["type": "control_request", "request_id": "hello", "request": ["subtype": "initialize", "hooks": ["PreToolUse": [["matcher": "*", "hookCallbackIds": ["before"], "timeout": 86400, "onFailure": "block"]]]]])
    }

    deinit { stop() }

    var isRunning: Bool { process.isRunning }

    func ask(_ words: String) { send(["type": "user", "message": ["role": "user", "content": .text(words)]]) }
    func interrupt() { send(["type": "control_request", "request_id": .text(UUID().uuidString), "request": ["subtype": "interrupt"]]) }
    /// From the next step on, it thinks with this.
    func think(_ m: Mind) {
        send(["type": "control_request", "request_id": .text(UUID().uuidString), "request": ["subtype": "set_model", "model": .text(m.model.rawValue)]])
        send(["type": "control_request", "request_id": .text(UUID().uuidString), "request": ["subtype": "apply_flag_settings", "settings": ["effortLevel": .text(m.effort.rawValue)]]])
    }
    /// Stops everything it started, too.
    func stop() {
        writing.async { [input] in try? input.fileHandleForWriting.close() }
        guard process.isRunning else { return }
        // Some people start it with a script of their own. Then the real one is a child of that.
        for p in Wire.family(process.processIdentifier) { kill(p, SIGTERM) }
    }
    private static func family(_ pid: pid_t) -> [pid_t] {
        var kids = [pid_t](repeating: 0, count: 64)
        let n = proc_listchildpids(pid, &kids, Int32(kids.count * MemoryLayout<pid_t>.size))
        return [pid] + kids.prefix(Int(max(0, min(n, 64)))).filter { $0 > 1 }.flatMap(family)
    }

    private func send(_ message: JSON) {
        let data = message.data + [10]
        writing.async { [input] in try? input.fileHandleForWriting.write(contentsOf: data) }
    }

    // MARK: Listening

    private func take(_ data: Data) {
        let lines = rest.withLock { rest -> [Data] in
            rest += data
            guard let last = rest.lastIndex(of: 10) else { return [] }
            defer { rest = Data(rest[(last + 1)...]) }
            return rest[..<last].split(separator: 10).map { Data($0) }
        }
        for line in lines { if let m = try? JSONDecoder().decode(JSON.self, from: line) { heard(m) } }
    }

    private func heard(_ m: JSON) {
        // What a helper of the helper does is its own business.
        let isMain = m["parent_tool_use_id"].text == nil
        switch m["type"].text {
        case "stream_event" where isMain:
            let e = m["event"]
            switch e["type"].text {
            case "content_block_start":
                let kind = e["content_block"]["type"].text, tool = kind == "tool_use" ? e["content_block"]["name"].text : nil
                coming.withLock { $0 = (tool ?? "", "", 0) }
                hear(tool.map { .starts(name: $0, input: "") } ?? (kind == "text" ? .newPart : .thinking))
            case "content_block_delta":
                if let t = e["delta"]["text"].text { hear(.text(t)) }
                // A whole website takes a while to write. This way you see it grow.
                if let more = e["delta"]["partial_json"].text, let now = coming.withLock({ c -> (String, String)? in
                    c.input += more
                    guard c.input.utf8.count > c.told + 240 || c.told == 0 && c.input.utf8.count > 60 else { return nil }
                    c.told = c.input.utf8.count
                    return (c.name, c.input)
                }) { hear(.starts(name: now.0, input: now.1)) }
            default: break
            }
        case "assistant" where isMain:
            for c in m["message"]["content"].list where c["type"].text == "tool_use" { hear(.uses(id: c["id"].text ?? "", name: c["name"].text ?? "", input: c["input"])) }
        case "user" where isMain:
            for c in m["message"]["content"].list where c["type"].text == "tool_result" {
                hear(.used(id: c["tool_use_id"].text ?? "", isError: c["is_error"].isTrue, text: c["content"].text ?? c["content"].list.compactMap { $0["text"].text }.joined(separator: "\n")))
            }
        case "result":
            hear(.done(isError: m["is_error"].isTrue, text: m["result"].text ?? m["errors"].list.compactMap(\.text).joined(separator: ", ")))
        case "rate_limit_event":
            let i = m["rate_limit_info"], windows = i["unifiedWindows"].object.values
            let most = windows.compactMap { $0["utilization"].number }.max() ?? i["utilization"].number ?? 0
            hear(.limit(used: most, isOut: i["status"].text == "rejected", until: i["resetsAt"].number.map { Date(timeIntervalSince1970: $0) }))
        case "control_request": reply(to: m)
        default: break
        }
    }

    // MARK: Answering

    private func reply(to m: JSON) {
        let id = m["request_id"], r = m["request"]
        @Sendable func back(_ response: JSON) { send(["type": "control_response", "response": ["subtype": "success", "request_id": id, "response": response]]) }
        switch r["subtype"].text {
        case "hook_callback":
            let i = r["input"], tool = i["tool_name"].text ?? ""
            Task {
                var out: [String: JSON] = ["hookEventName": "PreToolUse"]
                switch await answer(.before(tool: tool, input: i["tool_input"])) {
                case .go(let changed): out["permissionDecision"] = "allow"; if let changed { out["updatedInput"] = changed }
                case .ask(let why): out["permissionDecision"] = "ask"; out["permissionDecisionReason"] = .text(why)
                case .no(let why): out["permissionDecision"] = "deny"; out["permissionDecisionReason"] = .text(why)
                default: out["permissionDecision"] = "deny"
                }
                back(["hookSpecificOutput": .object(out)])
            }
        case "can_use_tool":
            Task {
                switch await answer(.may(tool: r["tool_name"].text ?? "", input: r["input"], why: r["decision_reason"].text ?? r["description"].text ?? "")) {
                case .go(let changed): back(["behavior": "allow", "updatedInput": changed ?? r["input"]])
                case .no(let why): back(["behavior": "deny", "message": .text(why)])
                default: back(["behavior": "deny", "message": "Not allowed."])
                }
            }
        case "mcp_message": serve(r["message"]) { back(["mcp_response": $0]) }
        default: send(["type": "control_response", "response": ["subtype": "error", "request_id": id, "error": "Phota doesn't know that."]])
        }
    }

    /// The frog's own tools, the way Claude Code wants to hear about them.
    private func serve(_ m: JSON, _ back: @escaping @Sendable (JSON) -> Void) {
        func result(_ r: JSON) -> JSON { ["jsonrpc": "2.0", "id": m["id"], "result": r] }
        switch m["method"].text {
        case "initialize": back(result(["protocolVersion": m["params"]["protocolVersion"], "capabilities": ["tools": [:]], "serverInfo": ["name": "phota", "version": "1"]]))
        case "tools/list": back(result(["tools": .list(tools.map(\.json))]))
        case "tools/call":
            let name = m["params"]["name"].text ?? "", input = m["params"]["arguments"], id = m["id"]
            Task {
                let content: JSON, isError: Bool
                switch await answer(.tool(name: name, input: input)) {
                case .said(let words, let bad): content = [["type": "text", "text": .text(words)]]; isError = bad
                case .sees(let image, let kind, let note): content = .list((note.isEmpty ? [] : [["type": "text", "text": .text(note)]]) + [["type": "image", "data": .text(image.base64EncodedString()), "mimeType": .text(kind)]]); isError = false
                case .no(let why): content = [["type": "text", "text": .text(why)]]; isError = true
                default: content = [["type": "text", "text": "done"]]; isError = false
                }
                back(["jsonrpc": "2.0", "id": id, "result": ["content": content, "isError": .bool(isError)]])
            }
        default: back(["jsonrpc": "2.0", "result": [:]])
        }
    }
}

extension Wire.Tool {
    /// "name: what it is". A * in front makes it a list, a # a number.
    nonisolated var json: JSON {
        if let schema { return ["name": .text(name), "description": .text(about), "inputSchema": schema] }
        var fields: [String: JSON] = [:]
        for (name, about) in needs.merging(maybe, uniquingKeysWith: { a, _ in a }) {
            fields[name] = about.hasPrefix("*") ? ["type": "array", "items": ["type": "string"], "description": .text(String(about.dropFirst()))] : ["type": about.hasPrefix("#") ? "number" : "string", "description": .text(about.hasPrefix("#") ? String(about.dropFirst()) : about)]
        }
        return ["name": .text(name), "description": .text(about), "inputSchema": ["type": "object", "properties": .object(fields), "required": .list(needs.keys.sorted().map { .text($0) })]]
    }
}
