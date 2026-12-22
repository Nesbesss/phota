#if DEBUG
import AppKit
import Metal

/// The cards between the chapters of a film, made with the frog itself:
///   Phota -film out.raw -title "photos|he finds all of them|searching|2|13" -size 1536x864 -scale 2 -fps 60 -until 3
extension Film {
    static func title(_ stage: Stage, _ options: UserDefaults) {
        let size = (options.string(forKey: "size") ?? "1512x950").split(separator: "x").compactMap { Double($0) }
        let scale = max(1, options.double(forKey: "scale")), fps = max(1, options.double(forKey: "fps")), until = options.double(forKey: "until")
        let p = (options.string(forKey: "title") ?? "").split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        func part(_ n: Int) -> String { p.count > n ? p[n] : "" }
        let name = part(0), more = part(1), kind = part(2), number = Int(part(3)) ?? 0, all = Int(part(4)) ?? 0
        let isBig = kind == "opening" || kind == "ending", w = Int(size[0] * scale), h = Int(size[1] * scale)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]; d.storageMode = .shared
        guard let target = stage.renderer.device.makeTexture(descriptor: d), let file = FileHandle(forWritingAtPath: options.string(forKey: "film")!) else { exit(1) }
        stage.sounds.isSilent = true
        let count = Int(Synth.rate) / 120, middle = size[0] / 2, floor = (size[1] * (isBig ? 0.50 : 0.545)).rounded(), unit = isBig ? 10.0 : 8.0, letter = isBig ? 12.0 : 7.0
        let frog = Frog(art: stage.frog.art), font = PixelFont.shared, sounds = stage.sounds
        frog.onMove = { sounds.frog($0) }
        frog.place(at: CGPoint(x: -90, y: floor), size: unit)
        frog.look(at: CGPoint(x: size[0], y: floor - 60))
        var bytes = [UInt8](repeating: 0, count: w * h * 4), sound: [Int16] = [], left = [Float](repeating: 0, count: count), right = left
        var t = 0.0, next = 0.0, shown = 0, done = Set<Int>(), body = FrogArt.canvas
        func once(_ id: Int, _ at: Double, _ what: () -> Void) { if t >= at, done.insert(id).inserted { what() } }
        let jobs = Dictionary(uniqueKeysWithValues: Frog.Job.allCases.map { ("\($0)", $0) }), leaves = kind == "ending" ? until + 9 : until - 0.62, starts = isBig ? 1.25 : 0.85
        while t < until {
            once(1, 0.08) { frog.hop(to: CGPoint(x: middle * 0.48, y: floor), height: 96); sounds.hop(96) }
            once(2, 0.56) { frog.hop(to: CGPoint(x: middle, y: floor), height: 120); sounds.hop(120) }
            once(3, 1.08) { frog.look(at: nil); if let j = jobs[kind] { frog.job = j }; if kind == "music" { frog.phones.goal = 1; frog.groove.goal = 1 } }
            if kind == "music", t > 1.1 { frog.beat += 114.0 / 60 / 120 }
            if kind == "opening" {
                // It tries on everything it has.
                for (n, j) in [Frog.Job.reading, .searching, .surfing, .building, .conjuring].enumerated() { once(10 + n, 2.9 + Double(n) * 0.52) { frog.job = j; sounds.select(n) } }
                once(20, 5.6) { frog.job = nil; frog.play(.croak); sounds.croak() }
            }
            if kind == "ending" { once(21, 3.4) { frog.job = .sleeping } }
            once(4, leaves) { frog.job = nil; frog.look(at: CGPoint(x: size[0], y: floor)); frog.hop(to: CGPoint(x: size[0] + 120, y: floor), height: 150); sounds.hop(150) }
            frog.step(1 / 120); sounds.step(1 / 120)
            // The letters come one by one, and go the same way.
            let gone = t > leaves ? Int((t - leaves) * 70) : 0, n = max(0, Int((t - starts) / (isBig ? 0.085 : 0.045))), rest = max(0, Int((t - starts - Double(name.count) * (isBig ? 0.085 : 0.045) - 0.1) / 0.022))
            if n > shown, shown < name.count { shown += 1; sounds.talk(Array(name)[shown - 1]) }
            sounds.synth.render(count, left: &left, right: &right)
            for i in 0..<count { sound.append(Int16(max(-1, min(1, left[i])) * 32767)); sound.append(Int16(max(-1, min(1, right[i])) * 32767)) }
            t += 1 / 120
            guard t >= next else { continue }
            next += 1 / fps
            frog.art.draw(frog.pose(), into: &body)
            func line(_ text: String, _ from: Int, _ to: Int, _ color: UInt32) -> Canvas {
                var c = Canvas(width: max(1, font.width(text) + 2), height: 16, originX: (font.width(text) + 2) / 2, originY: 0)
                var x = -c.originX
                for (i, l) in text.enumerated() { if i >= from, i < to { font.write(String(l), x, 0, color, on: &c) }; x += font[l].width }
                return c
            }
            var commands: MTLCommandBuffer?
            stage.renderer.draw(into: target, size: CGSize(width: size[0], height: size[1]), scale: scale, room: 4096, then: { commands = $0 }) { pen in
                var sky = Canvas(width: Int(size[0] / 4), height: Int(size[1] / 4), originX: 0, originY: 0)
                for i in 0..<46 {
                    let x = Int(seeded(i, 1) * Double(sky.width)), y = Int(seeded(i, 2) * Double(sky.height)), light = sin(t * (0.6 + seeded(i, 3)) + seeded(i, 4) * 6)
                    sky.set(x, y, light > 0.72 ? Style.paper : light > -0.2 ? 0x5B6470 : 0x2A3038)
                }
                pen.canvas(sky, id: 900, at: .zero, pixel: 4)
                let first = line(name, gone, min(shown, name.count), Style.paper)
                pen.canvas(first, id: 901, at: CGPoint(x: middle, y: floor + 26), pixel: letter)
                let second = line(more, gone * 2, rest, 0x9AA39A)
                pen.canvas(second, id: 902, at: CGPoint(x: middle, y: floor + 26 + letter * 15 + (isBig ? 8 : 6)), pixel: 3)
                // One dot for every chapter, and a flower where you are.
                if all > 0 {
                    var row = Canvas(width: all * 11 + 9, height: 11, originX: (all * 11 + 9) / 2, originY: 5)
                    var dots: [(Int, Int, UInt32)] = []
                    for i in 1...all {
                        let x = (i - 1) * 11 - row.originX + 9
                        if i == number, t > 0.9 { for (dx, dy) in [(0, -3), (0, 3), (-3, 0), (3, 0), (-2, -2), (2, -2), (-2, 2), (2, 2)] { dots.append((x + dx, dy, 0xFF8FA3)) }; dots.append((x, 0, 0xFFC23C)) } else { dots.append((x, 0, i < number ? 0x58C93B : 0x3A424C)) }
                    }
                    for (x, y, color) in dots { for (u, v) in [(0, 0), (1, 0), (0, 1), (1, 1)] { row.set(x + u, y + v, color) } }
                    pen.canvas(row, id: 903, at: CGPoint(x: middle, y: size[1] - 52), pixel: 3)
                }
                pen.canvas(body, id: 1, at: frog.screen(.zero, frog.pose()), pixel: frog.size)
            }
            commands?.waitUntilCompleted()
            target.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            file.write(Data(bytes))
        }
        if let track = options.string(forKey: "sound-track") { try? sound.withUnsafeBytes { Data($0) }.write(to: URL(filePath: track)) }
        stage.froggy.stop(); Thread.sleep(forTimeInterval: 0.05)
        exit(0)
    }

    /// A few words in the corner that say what you're looking at.
    struct Caption {
        var text = "", since = 0.0, was = "", height = 0.0, left = 28.0

        mutating func say(_ words: String, _ now: Double) { was = text; text = words == "-" ? "" : words.replacingOccurrences(of: "_", with: " "); since = now }
        func draw(_ pen: Renderer.Pen, _ now: Double) {
            let font = PixelFont.shared, t = now - since, isGoing = !was.isEmpty && t < 0.16
            let words = isGoing ? was : text
            guard !words.isEmpty else { return }
            let full = font.width(words) + 16, k = isGoing ? 1 - t / 0.16 : min(1, (t - (was.isEmpty ? 0 : 0.16)) / 0.24), wide = Int((Double(full) * (1 - (1 - k) * (1 - k))).rounded())
            guard wide > 6 else { return }
            var c = Canvas(width: full, height: 18, originX: 0, originY: 0)
            c.block(0..<wide, 0..<18, 0x58C93B)
            for (x, y) in (height > 0 ? [(0, 0), (1, 0), (0, 1)] : []) + [(0, 17), (1, 17), (0, 16)] { c.set(x, y, nil); c.set(wide - 1 - x, y, nil) }
            font.write(words, 8, 4, Style.ink, on: &c, columns: 0..<(wide - 5))
            pen.canvas(c, id: 910, at: CGPoint(x: left, y: height), pixel: 2)
        }
    }
}
#endif
