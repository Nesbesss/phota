import AppKit
import ApplicationServices

let version = "5.2.0-mac"
signal(SIGPIPE, SIG_IGN)

let readOnly: Set<String> = ["windows", "wait", "ui", "until", "pageText", "value", "settle", "findVisual", "state", "remember"]

func runAction(_ a: Map, _ op: String, _ i: Int, _ count: Int, _ changed: Bool, _ results: inout [Any], _ response: inout Map, _ shot: inout Map?) throws {
    switch op {
    case "windows": results.append(try Apps.windows(a))
    case "state":
        results.append(try Apps.state(a))
        if a.flag("warm") { Capture.warm(try Apps.window(a)) }
    case "ui": results.append(try Scan.ui(a))
    case "settle": results.append(try Scan.settle(a))
    case "until": results.append(try Scan.until(a))
    case "value": results.append(try Actions.value(a))
    case "setValue": results.append(try Actions.setValue(a))
    case "selectItem": results.append(try Actions.selectItem(a))
    case "scrollIntoView": results.append(try Actions.scrollIntoView(a))
    case "activate": results.append(try Actions.activate(a, &response))
    case "pageText": results.append(try Scan.pageText(a))
    case "focus": try Apps.focus(Apps.window(a))
    case "launch": results.append(try Apps.launch(a.str("app")))
    case "place": try Apps.place(a)
    case "click": try Actions.click(a)
    case "move": try Actions.move(a)
    case "moveRel": try Actions.active(Apps.window(a)); try Input.moveBy(a.num("dx"), a.num("dy"))
    case "drag":
        let w = a.has("window") ? try Apps.window(a) : nil
        let p = try Capture.translate(a, "x", "y", w), q = try Capture.translate(a, "toX", "toY", w)
        try Input.drag(p, q, a) { if let w { try Actions.active(w); try Actions.checkPoint(p, w); try Actions.checkPoint(q, w) } }
    case "scroll":
        let w = a.has("window") ? try Apps.window(a) : nil
        let p = try Capture.translate(a, "x", "y", w)
        if let w { try Actions.active(w); try Actions.checkPoint(p, w) }
        try Input.scroll(p, dx: a.num("dx", 0), dy: a.num("dy", 0), flags: Input.modifiers(a.str("modifiers", "").lowercased().split(separator: "+").map(String.init)))
    case "key": try Actions.key(a)
    case "text": try Actions.text(a)
    case "pasteText": try Actions.paste(a)
    case "filePick": results.append(try Actions.filePick(a))
    case "wait":
        let ms = Double(a.num("ms", a.has("title") || a.has("window") ? 2000 : 100))
        guard a.has("title") || a.has("window") else { try Session.pause(ms); return }
        let end = nowMs() + ms, start = nowMs()
        while true {
            if a.has("window") {
                let w = try Apps.window(a)
                if Apps.foreground() == w.id { results.append(["window": w.id, "active": true, "waitedMs": Int(nowMs() - start)] as Map); return }
            } else {
                let hits = try Apps.windows(["title": a.str("title")])
                if !hits.isEmpty { results.append(hits); return }
            }
            if nowMs() >= end { throw Failure("Window did not appear.") }
            try Session.pause(30)
        }
    case "remember": results.append(try Capture.remember(a))
    case "findVisual": let r = try Capture.findVisual(a); response["findVisual"] = r; results.append(r)
    case "ocr": results.append(try Capture.ocr(a, changed: changed))
    case "watch": shot = try Capture.watch(a, &results)
    case "reflex": results.append(try Capture.reflex(a, &response))
    case "shot":
        guard i == count - 1 else { throw Failure("Put shot last.") }
        shot = try Capture.shot(a, changed: changed, &results)
    case "see":
        try Session.pause(Double(min(400, a.num("ms", 250))))
        shot = try Capture.shot(["op": "shot", "window": a.num("window"), "max": a.num("max", 1440)], changed: true, &results)
    default: throw Failure("Not supported on macOS: \(op)")
    }
}

func execute(_ line: String) {
    var results: [Any] = [], response: Map = [:], shot: Map?, completed = 0, changed = false, op = "batch"
    defer { Session.setBatch(false) }
    do {
        guard let actions = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [Map], (1...32).contains(actions.count) else { throw Failure("Send 1 to 32 actions.") }
        var lone = 0
        for (i, raw) in actions.enumerated() {
            Session.attempted = false
            try Session.check()
            var a = raw
            op = try a.str("op")
            // window 0 means the one window found earlier in this batch.
            if let w = a["window"] as? Int, w == 0 {
                if lone == 0 { response["skipped"] = "Expected one window. Inspect the matches and use an explicit ID. Remaining actions skipped."; break }
                a["window"] = lone
            }
            if a.has("sourceFrame") { _ = try Capture.requireFrame(["frame": a["sourceFrame"]!, "window": a["window"] ?? 0]) }
            Overlay.begin(op, a)
            try autoreleasepool { try runAction(a, op, i, actions.count, changed, &results, &response, &shot) }
            if op == "windows" || op == "wait", let rows = results.last as? [Map] { lone = rows.count == 1 ? rows[0]["window"] as? Int ?? 0 : 0 }
            try Session.check()
            if op == "activate", response["needsForeground"] as? Bool == true {
                response["skipped"] = "No background action for this control. Focus the window and click it instead. Remaining actions skipped."
                break
            }
            if !readOnly.contains(op) { changed = ["ocr", "watch", "shot"].contains(op) ? false : true }
            completed += 1
        }
    } catch is Cancelled {
        if Session.attempted { response["attempted"] = true; response["uncertain"] = true }
    } catch {
        let m = (error as? Failure)?.message ?? "Action \(completed + 1) (\(op)) failed: \(error.localizedDescription)"
        response["error"] = m
        if Session.attempted { response["attempted"] = true; response["uncertain"] = true }
        else if op == "activate", m.hasSuffix("Pattern unavailable") { response["needsForeground"] = true }
    }
    if Session.reason != nil { return }
    response["completed"] = completed
    response["foreground"] = Apps.foreground()
    if !results.isEmpty { response["results"] = results }
    if let shot { response["shot"] = shot }
    Session.send(response)
}

func snapshot(_ args: [String]) -> Int32 {
    var pid = 0, title: String?, page = true, text = false, i = 0
    while i < args.count {
        switch args[i] {
        case "--includeText": text = true
        case "--pid" where i + 1 < args.count: i += 1; pid = Int(args[i]) ?? 0
        case "--title" where i + 1 < args.count: i += 1; title = args[i]
        case "--scope" where i + 1 < args.count: i += 1; page = args[i] == "page"
        default: Session.send(["ok": false, "error": "Usage: nassimdive-mac --snapshot [--pid <pid> | --title <text>] [--scope page|window] [--includeText]"]); return 1
        }
        i += 1
    }
    do {
        Dirty.start()
        let rows = try Apps.windows(["pid": pid, "title": title ?? ""]), fg = Apps.foreground()
        let pick = pid == 0 && title == nil ? rows.first { $0["window"] as? Int == fg } ?? rows.first : rows.first
        guard let row = pick, let id = row["window"] as? Int else { throw Failure("No matching window.") }
        let v = try Scan.ui(["op": "ui", "window": id, "limit": 200, "scope": page ? "page" : "window", "includeText": text])
        let list = v["controls"] as? [Map] ?? []
        Session.send(["ok": true, "window": id, "pid": row["pid"]!, "title": row["title"]!, "scope": page ? "page" : "window", "partial": v["partial"]!, "matches": rows.count,
                      "controls": list.filter { $0["type"] as? String != "Text" }, "text": list.filter { $0["type"] as? String == "Text" }.compactMap { $0["name"] }])
        return 0
    } catch { Session.send(["ok": false, "error": (error as? Failure)?.message ?? "\(error)"]); return 2 }
}

let args = Array(CommandLine.arguments.dropFirst())
if args == ["--version"] { print(version); exit(0) }
if args.first == "--check" || args.first == "--request" {
    if args.first == "--request" {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        CGRequestScreenCaptureAccess()
    }
    Session.send(["accessibility": AXIsProcessTrusted(), "screenRecording": CGPreflightScreenCaptureAccess()])
    exit(AXIsProcessTrusted() && CGPreflightScreenCaptureAccess() ? 0 : 3)
}
if args.first == "--snapshot" { exit(snapshot(Array(args.dropFirst()))) }
guard args == ["--session"] else { FileHandle.standardError.write(Data("Usage: nassimdive-mac --session | --snapshot | --check | --version\n".utf8)); exit(1) }

guard AXIsProcessTrusted() else {
    Session.send(["stopped": "permission", "error": "macOS Accessibility permission is off for the app that runs Nassimdive. Turn it on in System Settings > Privacy & Security > Accessibility, then restart that app."])
    exit(2)
}
// One session owns the desktop at a time. The lock dies with the process.
Session.lockFile = open(NSTemporaryDirectory() + "nassimdive.desktop.lock", O_CREAT | O_RDWR, 0o600)
guard Session.lockFile >= 0, flock(Session.lockFile, LOCK_EX | LOCK_NB) == 0 else { Session.send(["stopped": "closed", "error": "Another Nassimdive session owns this desktop."]); exit(2) }

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Input.loadLayout()
Dirty.start()
Overlay.show()
guard Overlay.watchEscape() else { Session.send(["stopped": "closed", "error": "Could not watch for Esc, so Nassimdive did not take control."]); exit(2) }

let worker = DispatchQueue(label: "nassimdive.worker", qos: .userInteractive)
Thread {
    let all = Displays.list(), stops = Overlay.bounds
    Session.send(["ready": true, "accessibility": "on", "idleSeconds": 0,
                  "displays": all.enumerated().map { ["display": $0 + 1, "primary": $1.primary, "bounds": box($1.bounds), "work": box($1.work), "stop": box(stops[$0])] as Map }])
    while let line = readLine(strippingNewline: true) {
        if line == "stop" { Session.stop("finished"); return }
        Session.setBatch(true)
        worker.async { execute(line) }
    }
    Session.stop("disconnected")
}.start()
app.run()
