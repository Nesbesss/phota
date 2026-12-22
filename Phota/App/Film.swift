#if DEBUG
import AppKit
import Metal

/// Plays the app without a window and writes every frame to a file, to check the animation frame by frame:
///   Phota -film out.raw -folders ~/Pictures -size 1512x950 -fps 30 -until 14 -do "2 click 756,480; 12 move 300,300"
enum Film {
    private static var busy: (any NSObjectProtocol)?

    /// With a visitor, it films the frog on top of a pretend desktop.
    static func run(_ stage: Stage, _ options: UserDefaults, visitor: Visitor? = nil) {
        if options.string(forKey: "title") != nil { return DispatchQueue.main.async { title(stage, options) } }
        let size = (options.string(forKey: "size") ?? "1512x950").split(separator: "x").compactMap { Double($0) }
        let scale = options.object(forKey: "scale") == nil ? 1 : options.double(forKey: "scale")
        let fps = max(1, options.object(forKey: "fps") == nil ? 30 : options.double(forKey: "fps")), until = options.double(forKey: "until"), from = options.double(forKey: "from")
        var cues = (options.string(forKey: "do") ?? "").split(separator: ";").map { $0.split(separator: " ").map(String.init) }.filter { $0.count >= 2 }
        // "say" types like a person does, a letter at a time. A _ is a space. And "glide" moves the pointer from one place to another.
        cues = cues.flatMap { cue -> [[String]] in
            guard let at = Double(cue[0]) else { return [] }
            if cue[1] == "say" { return cue[2].enumerated().map { ["\(at + Double($0.offset) * 0.085)", "type", String($0.element)] } }
            // "glide" is without the button, "drag" with.
            guard cue[1] == "glide" || cue[1] == "drag" else { return [cue] }
            let p = cue[2].split(separator: ",").compactMap { Double($0) }, isDrag = cue[1] == "drag"
            let way = (0...40).map { n in let k = seg(Double(n) / 40, 0, 1, .easeInOut); return ["\(at + 0.001 + Double(n) / 40 * p[4])", isDrag ? "pull" : "move", "\(mix(p[0], p[2], k)),\(mix(p[1], p[3], k))"] }
            return isDrag ? [["\(at)", "press", "\(p[0]),\(p[1])"]] + way + [["\(at + p[4] + 0.01)", "release"]] : way
        }.sorted { Double($0[0])! < Double($1[0])! }
        let w = Int(size[0] * scale), h = Int(size[1] * scale)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]; d.storageMode = .shared
        guard let target = stage.renderer.device.makeTexture(descriptor: d) else { exit(1) }
        // The sound track, a bit for every step.
        stage.sounds.isSilent = true
        let track = options.string(forKey: "sound-track"), part = Int(Synth.rate) / 120
        var sound: [Int16] = [], left = [Float](repeating: 0, count: part), right = left
        let path = options.string(forKey: "film")!
        if !path.hasPrefix("/dev/") { FileManager.default.createFile(atPath: path, contents: nil) }
        let file = FileHandle(forWritingAtPath: path)!
        stage.resize(CGSize(width: size[0], height: size[1]), scale: scale)
        let desktop = visitor.map { _ in Desktop(CGSize(width: size[0], height: size[1]), scale, options) }, paper = visitor?.paper ?? stage.paper
        visitor?.resize(CGSize(width: size[0], height: size[1]), scale: scale, floor: size[1] - Desktop.dock)
        if options.bool(forKey: "calm") { stage.calm = true }
        // "-athome YES" starts in Phota's own window, and films the frog when it goes out.
        let isHome = options.bool(forKey: "athome")
        if isHome { visitor?.isStageAsleep = { false } }
        if let visitor { stage.setup.guide = { [unowned visitor] in visitor.guide($0) }; stage.setup.thank = { [unowned visitor] in visitor.thank() }; stage.setup.hush = { [unowned visitor] in visitor.hush() } }
        if let visitor { stage.watch = { [unowned visitor] in visitor.teach($0) }; stage.lend = { [unowned stage, unowned visitor] in await visitor.takeOver(from: stage, $0) } }

        // How long the cues waited for the frog.
        var last = until, held = 0.0
        var t = 0.0, next = from, drawn = 0, slowest = 0.0, total = 0.0, steps = 0, gpu = 0.0, late: [(Double, Double)] = [], bytes = [UInt8](repeating: 0, count: w * h * 4)
        var scanned = 0.0, ready: [String] = []
        // "to keep_it 0.6" moves the pointer to something by its name, "to 400,300 0.6" to a spot, "carry" does that with the button
        // down, and "hit" clicks where it is. "note these_words" says something in the corner.
        var travel: (from: CGPoint, to: CGPoint, start: Double, long: Double, isDrag: Bool)?, caption = Caption(), sought: String?, arrow = CGPoint(x: size[0] * 0.8, y: size[1] * 0.7)
        if visitor != nil { caption.height = size[1] - 70; caption.left = 56 }
        func pass(_ cue: [String]) { if let visitor, !isHome || visitor.mood != .away { act(cue, visitor, stage) } else { act(cue, stage) } }
        let start = Date()
        func play() {
            var isTurn = false
            while true {
                // Everybody else on the main thread gets a turn after every picture, like loading a video.
                if isTurn { return DispatchQueue.main.async(execute: play) }
                // Never faster than real life, so reading files takes as long as it would.
                if t > Date().timeIntervalSince(start) { return DispatchQueue.main.asyncAfter(deadline: .now() + 0.002, execute: play) }
                while let cue = cues.first, let at = Double(cue[0]), t >= at + held {
                    // "idle" waits until it has said everything, "asked" until it wants a yes. "end" is the end.
                    if cue[1] == "idle", stage.froggy.isBusy || paper.isOpen && !paper.isTold { held += 1 / 120; break }
                    if cue[1] == "asked", stage.froggy.requests.isEmpty, stage.froggy.isBusy { held += 1 / 120; break }
                    // "till trance" waits for the frog to fall asleep, "till wall" until the photos are there.
                    if cue[1] == "till", "\(stage.scene)" != cue[2] { held += 1 / 120; break }
                    if cue[1] == "end" { last = t }
                    if !["type", "see", "fill", "pinch"].contains(cue[1]) { FileHandle.standardError.write(Data("cue \(String(format: "%.3f", t - from)) \(cue.dropFirst().joined(separator: " "))\n".utf8)) }
                    // "later 600" is ten hours further, "gone" and "back" is you.
                    if cue[1] == "later" { Jobs.ahead += (Double(cue[2]) ?? 0) * 60 }
                    if cue[1] == "gone" || cue[1] == "back" { stage.froggy.jobs.presence.pretend = cue[1] == "back" }
                    // "grant hands" is you, in System Settings. "outside yes" is another app in front of Phota.
                    if cue[1] == "grant", let n = Checks.Need(rawValue: cue[2]) { Checks.pretend?.insert(n) }
                    if cue[1] == "outside" { let isOut = cue[2] == "yes"; stage.setup.isOutside = { isOut } }
                    if cue[1] == "note" { caption.say(cue[2], t) }
                    if cue[1] == "to" || cue[1] == "carry" {
                        let p = cue[2].split(separator: ",").compactMap { Double($0) }, isOut = visitor.map { !isHome || $0.mood != .away } ?? false
                        if let goal = p.count == 2 ? CGPoint(x: p[0], y: p[1]) : middle(cue[2], isOut ? visitor!.things : stage.things) { travel = (arrow, goal, t, cue.count > 3 ? Double(cue[3]) ?? 0.6 : 0.6, cue[1] == "carry"); sought = p.count == 2 || cue[1] == "carry" ? nil : cue[2] }
                    }
                    if cue[1] == "worked", stage.froggy.jobs.isBusy { held += 1 / 120; break }
                    cues.removeFirst()
                    if ["hold", "letgo", "tap", "page"].contains(cue[1]) { FileHandle.standardError.write(Data("\(cue[1]) at \(String(format: "%.3f", t - from)) \(cue.count > 2 ? cue[2] : "")\n".utf8)) }
                    if let desktop { switch cue[1] { case "tap": desktop.key = ("tap", t + 0.3); case "hold": desktop.key = ("hold and talk", .infinity); case "letgo": desktop.key = nil; default: break } }
                    // "page Mail voice.aiff": another app, and what you're going to say there.
                    if cue[1] == "page" {
                        var all = options.volatileDomain(forName: UserDefaults.argumentDomain)
                        all["in"] = cue[2]; if cue.count > 3 { all["ears"] = cue[3] }
                        options.setVolatileDomain(all, forName: UserDefaults.argumentDomain)
                        desktop?.turn(to: cue[2])
                    } else if ["hit", "down", "up"].contains(cue[1]) {
                        pass(["0", ["hit": "click", "down": "press", "up": "release"][cue[1]]!, "\(arrow.x),\(arrow.y)"])
                    } else { pass(cue) }
                    if ["move", "pull", "click", "press"].contains(cue[1]) { let p = cue[2].split(separator: ",").compactMap { Double($0) }; if p.count > 1 { arrow = CGPoint(x: p[0], y: p[1]) } }
                }
                if let sought, travel != nil, let goal = middle(sought, (visitor.map { !isHome || $0.mood != .away } ?? false) ? visitor!.things : stage.things) { travel!.to = goal }
                if let way = travel {
                    let k = seg(t, way.start, way.start + way.long, .easeInOut)
                    arrow = CGPoint(x: mix(way.from.x, way.to.x, k), y: mix(way.from.y, way.to.y, k))
                    pass(["0", way.isDrag ? "pull" : "move", "\(arrow.x),\(arrow.y)"])
                    if k >= 1 { travel = nil; if way.isDrag { pass(["0", "release"]) } }
                }
                let before = Date()
                if let visitor { _ = visitor.step(1 / 120); if isHome { _ = stage.step(1 / 120) } } else { _ = stage.step(1 / 120) }
                let took = Date().timeIntervalSince(before)
                stage.sounds.synth.render(part, left: &left, right: &right)
                if track != nil, t >= from { for i in 0..<part { sound.append(Int16(max(-1, min(1, left[i])) * 32767)); sound.append(Int16(max(-1, min(1, right[i])) * 32767)) } }
                slowest = max(slowest, took); total += took; steps += 1
                if took > 0.008 { late.append((took, t)) }
                t += 1 / 120
                if stage.library.isDone, scanned == 0 { scanned = t }
                if scanned > 0, ready.count < Int((t - scanned) / 2) { ready.append("\(stage.library.items.indices.count(where: stage.wall.hasPicture))") }
                if t >= next {
                    var done: MTLCommandBuffer?
                    if let visitor, let desktop, !isHome || visitor.mood != .away {
                        desktop.draw(into: target, t)
                        visitor.draw(into: target, isOver: true) { done = $0 }
                    } else { stage.draw(into: target) { done = $0 } }
                    if !caption.text.isEmpty || t - caption.since < 0.2 { stage.renderer.draw(into: target, size: CGSize(width: size[0], height: size[1]), scale: scale, room: 4096, isOver: true, then: { done = $0 }) { caption.draw($0, t) } }
                    done?.waitUntilCompleted()
                    if let done { gpu = max(gpu, done.gpuEndTime - done.gpuStartTime) }
                    target.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
                    if options.bool(forKey: "pointer"), let p = visitor.map(\.pointer) ?? stage.pointer { drawPointer(&bytes, w, h, Int(p.x * scale), Int(p.y * scale), Int(2 * scale)) }
                    file.write(Data(bytes))
                    next += 1 / fps; drawn += 1; isTurn = true
                }
                if t > last {
                    FileHandle.standardError.write(Data("scene \(stage.scene), \(drawn) frames, \(stage.library.items.count) items, step \(String(format: "%.2f ms average, %.2f ms slowest, graphics %.2f ms slowest", total / Double(steps) * 1000, slowest * 1000, gpu * 1000)) \(late.count) late: \(late.sorted { $0.0 > $1.0 }.prefix(10).map { String(format: "%.0f ms at %.2f", $0.0 * 1000, $0.1) })\n".utf8))
                    FileHandle.standardError.write(Data("scan over at \(String(format: "%.1f", scanned)) s, pictures ready every 2 s after that: \(ready.joined(separator: " "))\n".utf8))
                    if let track { try? sound.withUnsafeBytes { Data($0) }.write(to: URL(filePath: track)) }
                    stage.pictures.save(); stage.froggy.stop()
                    Thread.sleep(forTimeInterval: 0.05)
                    exit(0)
                }
            }
        }
        // Without a window, macOS would slow everything down.
        busy = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "film")
        DispatchQueue.main.async(execute: play)
    }

    /// Films have no mouse, so this shows where it would be.
    private static func drawPointer(_ bytes: inout [UInt8], _ w: Int, _ h: Int, _ x: Int, _ y: Int, _ k: Int) {
        let rows = ["#", "##", "#o#", "#oo#", "#ooo#", "#oooo#", "#ooooo#", "#oooooo#", "#ooooooo#", "#ooooo###", "#oo#oo#", "#o# #oo#", "##  #oo#", "     ##"]
        for (r, row) in rows.enumerated() { for (c, dot) in row.enumerated() where dot != " " {
            for v in y + r * k..<y + (r + 1) * k { for u in x + c * k..<x + (c + 1) * k where u >= 0 && v >= 0 && u < w && v < h {
                let i = (v * w + u) * 4, l: UInt8 = dot == "#" ? 0 : 255
                bytes[i] = l; bytes[i + 1] = l; bytes[i + 2] = l
            } }
        } }
    }

    private static func tell(_ things: [Described]) { FileHandle.standardError.write(Data(("tell\n" + things.map { "\($0.role.rawValue) \($0.name) \(Int($0.frame.minX)),\(Int($0.frame.minY)) \(Int($0.frame.width))x\(Int($0.frame.height))" }.joined(separator: "\n") + "\n").utf8)) }
    /// Where the thing with this name is.
    private static func middle(_ name: String, _ things: [Described]) -> CGPoint? {
        let r = things.last { $0.name.lowercased().hasPrefix(name.lowercased().replacingOccurrences(of: "_", with: " ")) }?.frame
        if r == nil { FileHandle.standardError.write(Data("there is no \(name)\n".utf8)) }
        return r.map { CGPoint(x: $0.midX, y: $0.midY) }
    }

    private static func act(_ cue: [String], _ v: Visitor, _ stage: Stage) {
        let p = cue.count > 2 ? cue[2].split(separator: ",").compactMap { Double($0) } : [], at = p.count > 1 ? CGPoint(x: p[0], y: p[1]) : .zero
        switch cue[1] {
        case "tap": v.tap()
        case "teach": v.teach(cue.count > 2 ? cue[2].replacingOccurrences(of: "_", with: " ") : "")
        case "see": PretendEyes.now?.see(cue[2])
        case "hide": PretendEyes.now?.hide(cue[2] == "yes")
        case "fill": PretendPage.shared.isOpen = true; if let k = cue[2].firstIndex(of: "="), let i = PretendPage.shared.index(cue[2][..<k].replacingOccurrences(of: "_", with: " ")) { PretendPage.shared.set(i, cue[2][cue[2].index(after: k)...].replacingOccurrences(of: "_", with: " ")) }
        case "tricks": v.showTricks()
        case "send": PretendPage.shared.send()
        case "clear": PretendPage.shared.clear()
        case "stop": v.pressStop()
        case "hold": v.hold()
        case "letgo": v.letGo()
        case "nevermind": v.neverMind()
        case "elsewhere": v.lostKeys()
        case "click": if v.press(at: at) { v.release(at: at) } else { v.click(at: at) }
        case "move": v.move(to: at)
        case "press": _ = v.press(at: at)
        case "pull": v.drag(to: at)
        case "release": v.release(at: v.pointer ?? .zero)
        case "type": for c in cue[2] { _ = v.key(0, c == "_" ? " " : String(c)) }
        case "key": _ = v.key(UInt16(cue[2]) ?? 0, "")
        case "button": v.press(button: cue[2])
        case "feed": v.feed([cue[2]])
        case "scroll": v.scroll(p[0])
        case "tell": tell(v.things)
        case "on": if let p = middle(cue[2], v.things) { v.move(to: p); if v.press(at: p) { v.release(at: p) } else { v.click(at: p) } }
        default: break
        }
    }

    private static func act(_ cue: [String], _ stage: Stage) {
        let p = cue.count > 2 ? cue[2].split(separator: ",").compactMap { Double($0) } : [], at = p.count > 1 ? CGPoint(x: p[0], y: p[1]) : CGPoint(x: stage.size.width / 2, y: stage.size.height / 2)
        switch cue[1] {
        case "click": stage.click(at: at)
        case "move": stage.move(to: at)
        case "away": stage.move(to: nil)
        case "press": _ = stage.press(at: at)
        case "pull": stage.drag(to: at)
        case "release": stage.release()
        case "shift": _ = stage.key(UInt16(cue[2]) ?? 0, "", shift: true)
        case "type": for c in cue[2] { _ = stage.key(0, c == "_" ? " " : String(c)) }
        case "key": _ = stage.key(UInt16(cue[2]) ?? 0, "")
        case "pinch": stage.pinch(p[2], at: at, ended: false)
        case "unpinch": stage.pinch(1, at: at, ended: true)
        case "button": stage.press(button: cue[2])
        case "teach": stage.teach(cue.count > 2 ? cue[2].replacingOccurrences(of: "_", with: " ") : "")
        case "tricks": stage.showTricks()
        case "cap": if cue[2] == "down" { stage.holdCap(true) } else { stage.holdCap(false); stage.greet() }
        case "setup": stage.startSetup()
        case "hear": stage.hear(cue[2].replacingOccurrences(of: "_", with: " "))
        case "feed": stage.feed([cue[2]])
        case "bigger": stage.bigger(Double(cue[2]) ?? 1.5)
        case "scroll": stage.scroll(0, p[0], ended: false, momentum: true)
        case "tell": tell(stage.things)
        case "on": if let p = middle(cue[2], stage.things) { stage.move(to: p); stage.click(at: p) }
        case "over": if let p = middle(cue[2], stage.things) { stage.move(to: p) }
        case "grab": if let p = middle(cue[2], stage.things) { stage.move(to: p); _ = stage.press(at: p) }
        default: break
        }
    }
}

/// A pretend desktop with a pretend app, for the frog to sit on. What gets typed shows up in its window.
private final class Desktop {
    static let dock = 76.0
    private let size: CGSize, scale: Double, context: CGContext, file: String?, isDark: Bool, hasKey: Bool
    private var typed: String?, isDrawn = false, name: String, wasDown: String?, changes = -1
    /// What you do with the key now, and until when.
    var key: (what: String, until: Double)?

    init(_ size: CGSize, _ scale: Double, _ options: UserDefaults) {
        self.size = size; self.scale = scale
        file = options.string(forKey: "types"); isDark = options.bool(forKey: "dark"); name = options.string(forKey: "in") ?? "Notes"
        hasKey = options.bool(forKey: "keycap")
        context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: Int(size.width * scale) * 4, space: Color.space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.translateBy(x: 0, y: size.height * scale); context.scaleBy(x: scale, y: -scale)
        if name == "Browser" { PretendPage.shared.place(in: window) }
    }

    private var window: CGRect { CGRect(x: (size.width * 0.13).rounded(), y: 74, width: (size.width * 0.74).rounded(), height: size.height - 74 - 130) }

    func turn(to page: String) { name = page; isDrawn = false; if let file { try? FileManager.default.removeItem(atPath: file) } }

    func draw(into target: MTLTexture, _ now: Double) {
        if let k = key, now > k.until { key = nil }
        if hasKey, key?.what != wasDown { wasDown = key?.what; isDrawn = false }
        let words = file.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }
        if PretendPage.shared.isOpen, changes != PretendPage.shared.changes { changes = PretendPage.shared.changes; isDrawn = false }
        if !isDrawn || words != typed { typed = words; isDrawn = true; paint() }
        target.replace(region: MTLRegionMake2D(0, 0, context.width, context.height), mipmapLevel: 0, withBytes: context.data!, bytesPerRow: context.bytesPerRow)
    }

    private func paint() {
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        NSGradient(colors: isDark ? [NSColor(red: 0.07, green: 0.09, blue: 0.16, alpha: 1), NSColor(red: 0.20, green: 0.14, blue: 0.28, alpha: 1)] : [NSColor(red: 0.49, green: 0.68, blue: 0.86, alpha: 1), NSColor(red: 0.93, green: 0.79, blue: 0.72, alpha: 1)])!.draw(in: CGRect(origin: .zero, size: size), angle: 90)
        func box(_ r: CGRect, _ radius: Double, _ c: NSColor) { c.setFill(); NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill() }
        func write(_ s: String, _ r: CGRect, _ size: Double, _ weight: NSFont.Weight = .regular, _ c: NSColor) {
            let style = NSMutableParagraphStyle(); style.lineSpacing = 6
            NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: c, .paragraphStyle: style]).draw(in: r)
        }
        let paper: NSColor = isDark ? NSColor(white: 0.13, alpha: 1) : .white, ink: NSColor = isDark ? .white : .black, gray = NSColor(white: isDark ? 0.62 : 0.45, alpha: 1)
        box(CGRect(x: 0, y: 0, width: size.width, height: 30), 0, paper.withAlphaComponent(0.72))
        write(name, CGRect(x: 48, y: 6, width: 200, height: 20), 13, .bold, ink)
        write("File    Edit    View    Window    Help", CGRect(x: 48 + 9.0 * Double(name.count) + 18, y: 6, width: 400, height: 20), 13, .regular, ink)
        let w = window
        context.setShadow(offset: CGSize(width: 0, height: -14), blur: 44, color: CGColor(gray: 0, alpha: 0.38))
        box(w, 12, paper)
        context.setShadow(offset: .zero, blur: 0, color: nil)
        for (n, c) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() { c.setFill(); NSBezierPath(ovalIn: CGRect(x: w.minX + 16 + Double(n) * 20, y: w.minY + 16, width: 12, height: 12)).fill() }
        if name == "Browser" { form(w, box, write, paper, ink, gray) } else {
        let text = CGRect(x: w.minX + 70, y: w.minY + 64, width: w.width - 140, height: w.height - 80)
        let said = typed ?? "", isMail = name == "Mail"
        write(isMail ? "Keys for the apartment" : "Weekend in Lisbon", text, 30, .bold, ink)
        write(isMail ? "From Marta, today 10:12\n\nHi! Your apartment is ready from 15:00 on Friday. What time do you think you will arrive? I can wait until 18:00, after that the key is in the box at the door. And do you need a parking spot? It costs 12 euros a night.\n\nMarta" : "Things to sort out before we go.\n\nTrain to the airport leaves at 7:40. The apartment is on the third floor, and the key is in a box next to the door.", text.offsetBy(dx: 0, dy: 56), 18, .regular, gray)
        if isMail { box(CGRect(x: text.minX, y: text.minY + 268, width: text.width, height: 1), 0, gray.withAlphaComponent(0.4)) }
        write(said + (file == nil ? "" : "|"), text.offsetBy(dx: 0, dy: isMail ? 288 : 176), 18, .regular, ink)
        }
        if hasKey {
            // The key you'd press, in the corner.
            let isDown = key != nil, k = CGRect(x: size.width - 176, y: size.height - 74 + (isDown ? 4 : 0), width: 108, height: 50)
            if !isDown { box(k.offsetBy(dx: 0, dy: 5), 10, NSColor(white: 0.62, alpha: 1)) }
            box(k, 10, isDown ? NSColor(red: 0.35, green: 0.79, blue: 0.23, alpha: 1) : .white)
            write("right \u{2318}", CGRect(x: k.minX + 24, y: k.minY + 14, width: 90, height: 24), 17, .semibold, isDown ? .white : .black)
            if let key { write(key.what, CGRect(x: k.minX - (key.what == "tap" ? 40 : 124), y: k.minY + 14, width: 120, height: 24), 17, .semibold, .black) }
        }
        let icons: [NSColor] = [.systemBlue, .systemGreen, .systemOrange, .systemPink, .systemTeal, .systemIndigo, .systemGray], d = CGRect(x: size.width / 2 - 190, y: size.height - 66, width: 380, height: 58)
        box(d, 16, paper.withAlphaComponent(0.5))
        for (n, c) in icons.enumerated() { box(CGRect(x: d.minX + 14 + Double(n) * 51, y: d.minY + 8, width: 42, height: 42), 10, c) }
        NSGraphicsContext.current = nil
    }

    /// A page to book a room, for the frog's hands.
    private func form(_ w: CGRect, _ box: (CGRect, Double, NSColor) -> Void, _ write: (String, CGRect, Double, NSFont.Weight, NSColor) -> Void, _ paper: NSColor, _ ink: NSColor, _ gray: NSColor) {
        let page = PretendPage.shared
        box(CGRect(x: w.minX + 200, y: w.minY + 9, width: w.width - 400, height: 27), 8, gray.withAlphaComponent(0.14))
        write(page.address, CGRect(x: w.midX - 90, y: w.minY + 14, width: 300, height: 20), 13, .regular, gray)
        write(page.title, CGRect(x: w.minX + 90, y: w.minY + 66, width: 600, height: 44), 32, .bold, ink)
        guard !page.isSent else {
            write(page.thanks, CGRect(x: w.minX + 90, y: w.minY + 126, width: 700, height: 30), 20, .regular, gray)
            return box(CGRect(x: w.minX + 90, y: w.minY + 186, width: w.width - 180, height: 300), 14, NSColor(red: 0.62, green: 0.78, blue: 0.86, alpha: 1))
        }
        let blue = NSColor(red: 0.13, green: 0.36, blue: 0.78, alpha: 1)
        for (i, t) in page.things.enumerated() where !t.frame.isEmpty {
            let f = t.frame
            switch t.role {
            case "Edit", "ComboBox":
                write(t.name, CGRect(x: f.minX, y: f.minY - 23, width: 300, height: 20), 14, .medium, gray)
                box(f, 8, page.hot == i ? blue : gray.withAlphaComponent(0.45)); box(f.insetBy(dx: page.hot == i ? 2 : 1, dy: page.hot == i ? 2 : 1), 7, paper)
                write(t.value, CGRect(x: f.minX + 14, y: f.minY + 10, width: f.width - 28, height: f.height - 12), 17, .regular, ink)
                if t.role == "ComboBox" { write("\u{25BE}", CGRect(x: f.maxX - 28, y: f.minY + 10, width: 20, height: 24), 17, .regular, gray) }
            case "CheckBox", "RadioButton":
                let b = CGRect(x: f.minX, y: f.midY - 11, width: 22, height: 22), r = t.role == "CheckBox" ? 5.0 : 11
                box(b, r, t.isOn ? blue : gray.withAlphaComponent(0.6)); if !t.isOn { box(b.insetBy(dx: 1.5, dy: 1.5), r - 1, paper) } else if r > 6 { box(b.insetBy(dx: 7, dy: 7), 4, .white) } else { write("\u{2713}", CGRect(x: b.minX + 5, y: b.minY + 1, width: 20, height: 20), 15, .bold, .white) }
                write(t.role == "CheckBox" ? "Breakfast, 12 euros a day" : t.value, CGRect(x: f.minX + 34, y: f.midY - 11, width: 300, height: 24), 17, .regular, ink)
            default:
                box(f, 10, blue); write(t.name, CGRect(x: f.midX - Double(t.name.count) * 5, y: f.minY + 13, width: f.width, height: 24), 18, .semibold, .white)
            }
        }
    }
}
#endif
