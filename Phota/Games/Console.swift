import Foundation

/// The other end of the box: starts a game, tells it which keys you hold, and shows what it draws. A game that hangs or eats
/// too much gets switched off.
final class Console {
    /// The one you're playing right now. Your keys are for this one.
    private(set) static weak var now: Console?

    nonisolated struct Game: Equatable, Sendable { var code: String, w: Int, h: Int }
    enum Beep: Int, CaseIterable { case hop = 1, eat = 2, hit = 4, win = 8, lose = 16, tick = 32 }

    let game: Game
    private(set) var picture: Canvas?, score = 0, isOver = false, trouble: String?
    private var line: Line?, held = 0, fresh = 0, due = 0.0
    var onBeep: (Beep) -> Void = { _ in }, onOver: (Int) -> Void = { _ in }, onStop: () -> Void = {}
    var isOn: Bool { line != nil }

    init(_ game: Game) { self.game = game }

    // MARK: On and off

    func play() {
        if Console.now !== self { Console.now?.stop() }
        Console.now = self
        guard line == nil else { return }
        trouble = nil; held = 0; fresh = 0; due = 0; isOver = false
        line = Line(game, font: Console.font)
        if line == nil { trouble = "it doesn't start" } else { line!.step(0, 0) }
    }

    func stop() {
        guard line != nil else { return }
        line?.close(); line = nil
        if Console.now === self { Console.now = nil }
        onStop()
    }
    deinit { line?.close() }

    // MARK: Keys

    /// Space, return or a click is a. x is b.
    private static func button(_ code: UInt16, _ text: String) -> Int? {
        switch code {
        case 123: 1
        case 124: 2
        case 126: 4
        case 125: 8
        case 49, 36, 76: 16
        default: switch text.lowercased() { case "a": 1; case "d": 2; case "w": 4; case "s": 8; case "z": 16; case "x": 32; default: nil }
        }
    }

    /// True if the game wants this key. Escape is how you get out.
    func down(_ code: UInt16, _ text: String, again: Bool = false) -> Bool {
        if code == 53 { stop(); return true }
        guard let k = Console.button(code, text) else { return false }
        if !again { held |= k; fresh |= k }
        return true
    }
    func up(_ code: UInt16, _ text: String) { if let k = Console.button(code, text) { held &= ~k } }
    func tap() { fresh |= 16 }

    // MARK: Time

    /// True if there's a new picture.
    func step(_ dt: Double) -> Bool {
        guard let line else { return false }
        due = min(due + dt, 0.1)
        var isNew = false
        if let f = line.take() {
            switch f {
            case .picture(let dots, let s, let beeps, let isEnd):
                picture = Canvas(width: game.w, height: game.h, pixels: dots); score = s; isNew = true
                for b in Beep.allCases where beeps & b.rawValue != 0 { onBeep(b) }
                if isEnd, !isOver { onOver(s) }
                isOver = isEnd
            case .trouble(let words): trouble = words; stop(); return true
            }
        }
        if line.isStuck { trouble = "it got stuck, so i switched it off"; stop(); return true }
        if due >= 1 / 30, !line.isBusy { due -= 1 / 30; line.step(held, fresh); fresh = 0 }
        return isNew
    }

    // MARK: Trying it out

    /// Plays it for a few seconds as fast as it goes, pressing whatever. Says what went wrong, and how it looks.
    static func tryOut(_ game: Game, steps: Int = 150) async -> (picture: Canvas?, trouble: String?) {
        let (dots, trouble) = await rush(game, steps, font)
        return (dots.map { Canvas(width: game.w, height: game.h, pixels: $0) }, trouble)
    }

    @concurrent private nonisolated static func rush(_ game: Game, _ steps: Int, _ font: JSON) async -> ([SIMD4<UInt8>]?, String?) {
        guard let line = Line(game, font: font) else { return (nil, "it doesn't start") }
        defer { line.close() }
        var last: [SIMD4<UInt8>]?
        for n in 0..<max(1, steps) {
            // For a moment nothing, and then a bit of everything.
            let held = n < 10 ? 0 : [1, 0, 2, 4, 0, 8, 2, 16][n / 6 % 8], fresh = n >= 10 && n % 6 == 0 ? held | (n % 24 == 0 ? 16 : 0) : 0
            line.step(held, fresh)
            while true {
                if let f = line.take() { if case .picture(let c, _, _, let isEnd) = f { if !isEnd || last == nil { last = c }; break }; if case .trouble(let words) = f { return (last, words + " after \(n) steps") } }
                if line.isStuck { return (last, "step() never came back, after \(n) steps. there's probably a loop in it that doesn't end") }
                try? await Task.sleep(for: .microseconds(300))
            }
        }
        return (last, nil)
    }

    // MARK: The line to the box

    /// Phota's own letters, so a game can write with them.
    private static let font: JSON = .object(Dictionary(uniqueKeysWithValues: (32...126).map { n in
        let c = Character(UnicodeScalar(UInt8(n))), g = PixelFont.shared[c]
        return (String(c), .list([.number(Double(g.width))] + g.dots.flatMap { [.number(Double($0.x)), .number(Double($0.y))] }))
    }))

    nonisolated enum Frame: Sendable { case picture([SIMD4<UInt8>], Int, Int, Bool), trouble(String) }

    /// Talks to the other program. One thread listens, so nobody ever has to wait for a game.
    nonisolated final class Line: @unchecked Sendable {
        private let process = Process(), into = Pipe(), outOf = Pipe(), lock = NSLock(), w: Int, h: Int
        private var frames: [Frame] = [], asked: ContinuousClock.Instant?, checked = 0, isClosed = false

        private static let box: String = Bundle.main.url(forResource: "box", withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""

        init?(_ g: Game, font: JSON) {
            w = g.w; h = g.h
            guard let me = Bundle.main.executableURL else { return nil }
            process.executableURL = me
            process.arguments = ["-arcade"]
            process.environment = [:]
            process.currentDirectoryURL = URL(filePath: "/")
            process.standardInput = into; process.standardOutput = outOf; process.standardError = FileHandle.nullDevice
            // If the game is gone, writing to it is no reason to go too.
            _ = fcntl(into.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            guard (try? process.run()) != nil else { return nil }
            asked = .now + .seconds(4)
            let start: JSON = ["w": .number(Double(w)), "h": .number(Double(h)), "font": font, "box": .text(Line.box), "code": .text(g.code)]
            write(start.line + "\n")
            let thread = Thread { [weak self, outOf] in Line.listen(outOf.fileHandleForReading.fileDescriptor) { self?.heard($0) ?? false } }
            thread.name = "phota.game"; thread.qualityOfService = .userInteractive
            thread.start()
        }

        private func write(_ s: String) { let d = Array(s.utf8); var at = 0; while at < d.count { let n = d[at...].withUnsafeBytes { Darwin.write(into.fileHandleForWriting.fileDescriptor, $0.baseAddress, $0.count) }; if n <= 0 { return }; at += n } }

        private static func listen(_ from: Int32, _ hear: (Data) -> Bool) {
            func read(_ count: Int) -> Data? {
                var d = Data(count: count), at = 0
                while at < count { let n = d.withUnsafeMutableBytes { Darwin.read(from, $0.baseAddress! + at, count - at) }; if n <= 0 { return nil }; at += n }
                return d
            }
            while let head = read(4) {
                let long = Int(head.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).littleEndian })
                guard long >= 8, long < 60_000, let d = read(long), hear(d) else { return }
            }
        }

        private func heard(_ d: Data) -> Bool {
            let b = Array(d), f: Frame
            if b[0] == 0, b.count == 8 + w * h {
                let score = Int(Int32(bitPattern: UInt32(b[4]) | UInt32(b[5]) << 8 | UInt32(b[6]) << 16 | UInt32(b[7]) << 24))
                f = .picture((0..<w * h).map { Line.paint[Int(b[8 + $0])] ?? .zero }, score, Int(b[1]), b[2] != 0)
            } else { f = .trouble(String(decoding: b[8...], as: UTF8.self)) }
            return lock.withLock { frames.append(f); asked = nil; return !isClosed }
        }

        /// The paint box of the icons, and three greens more for snakes.
        private static let paint: [SIMD4<UInt8>?] = (0..<256).map { n in
            guard n > 32, n < 127 else { return nil }
            let c = Character(UnicodeScalar(UInt8(n)))
            return (Icons.paint[c] ?? ["j": 0x1C5230, "q": 0x3FA82C, "h": 0x173F2B][c]).map { Color.bytes(Color.p3($0)) }
        }

        func step(_ held: Int, _ fresh: Int) { lock.withLock { if asked.map({ $0 < .now }) ?? true { asked = .now } }; write("\(held) \(fresh)\n") }
        func take() -> Frame? { lock.withLock { frames.isEmpty ? nil : frames.removeFirst() } }
        /// It hasn't answered yet.
        var isBusy: Bool { lock.withLock { asked != nil || !frames.isEmpty } }

        /// It takes much too long, or way too much memory.
        var isStuck: Bool {
            if let a = lock.withLock({ asked }), a.duration(to: .now) > .seconds(1.6) { return true }
            checked += 1
            guard checked % 30 == 0 else { return false }
            var use = rusage_info_v0()
            let answer = withUnsafeMutablePointer(to: &use) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(process.processIdentifier, RUSAGE_INFO_V0, $0) } }
            return answer == 0 && use.ri_phys_footprint > 400_000_000
        }

        func close() {
            lock.withLock { isClosed = true }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            try? into.fileHandleForWriting.close()
        }
    }

    // MARK: Ready to play

    nonisolated static let ready = ["snake", "bricks", "hop", "flies"]
    static func about(_ name: String) -> (color: String, icon: String, words: String) {
        switch name {
        case "snake": ("forest", "", "arrow keys. eat flies")
        case "bricks": ("night", "", "arrows. space to begin")
        case "hop": ("teal", "", "space to hop")
        default: ("purple", "", "arrows. space: tongue")
        }
    }
    static func code(_ name: String) -> String? { ready.contains(name) ? Bundle.main.url(forResource: name, withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) } : nil }
}
