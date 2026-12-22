import Foundation

/// The lyrics on a card: the line that's being sung stands out, and the rest slides by.
struct Verse {
    /// One row of letters on the card, and which line of the song it's from.
    private struct Row { var line: Int, text: String, y: Int }

    private(set) var song: Song?
    private var state = Lyrics.State.quiet, rows: [Row] = [], madeFor: (Lyrics.Sheet, Int, Int)?
    private(set) var line = -1
    private var along = 0.0, slide = 0.0, goal = 0.0, part = 0.0, wasPixel = -1, wasRow = 0

    /// A line shows up a moment early, so you can sing along.
    private static let early = 0.2

    /// How it's written: bigger on a wide card.
    static func scale(_ size: CardSpec.Size) -> Int { size == .wide ? 2 : 1 }
    static func height(_ size: CardSpec.Size) -> Int { switch size { case .small: 55; case .medium: 77; case .wide: 108 } }

    private var lines: [Lyrics.Line] { if case .here(let s) = state { switch s { case .timed(let l), .plain(let l): l; default: [] } } else { [] } }
    private var isTimed: Bool { if case .here(.timed) = state { true } else { false } }

    /// What's sung right now, for a folded card and for someone who listens.
    var words: String {
        if isTimed { return lines.indices.contains(line) && !lines[line].text.isEmpty ? lines[line].text : song?.title ?? "" }
        return song?.title ?? ""
    }
    /// Instead of lyrics.
    var excuse: String {
        switch state {
        case .quiet: "play a song"
        case .looking: "looking for the words"
        case .offline: "i can't reach the lyrics now"
        case .here(.instrumental): "no words, just music"
        case .here(.none): "nobody wrote these words down yet"
        case .here: ""
        }
    }

    /// True if it looks different from a moment ago.
    mutating func step(_ dt: Double, room: Int, size: CardSpec.Size, calm: Bool, wrap: (String, Int) -> [String]) -> Bool {
        let (now, position) = Lyrics.shared.playing(), new = Lyrics.shared.state(of: now), k = Verse.scale(size)
        var hasChanged = now != song || new != state
        song = now; state = new
        if case .here(let sheet) = new, madeFor.map({ $0.0 != sheet || $0.1 != room || $0.2 != k }) ?? true {
            madeFor = (sheet, room, k)
            rows = []; line = -1
            var y = 0
            for (n, l) in lines.enumerated() {
                for t in l.text.isEmpty ? ["· · ·"] : wrap(l.text, room / k) { rows.append(Row(line: n, text: t, y: y)); y += 10 * k + 1 }
                y += 3 * k
            }
            along = position; goal = place(position); slide = goal
            hasChanged = true
        }
        // The music app tells its time now and then, and may be a hair behind. Then a line shouldn't jump back.
        if position > along || along - position > 0.6 { along = position }
        let at = isTimed ? (lines.lastIndex { $0.at <= along + Verse.early } ?? -1) : -1
        if at != line { line = at; hasChanged = true }
        goal = place(along)
        slide = calm || abs(goal - slide) > 400 ? goal : goal + (slide - goal) * exp(-dt * 9)
        if abs(goal - slide) < 0.3 { slide = goal }
        let row = Int(slide.rounded())
        if row != wasRow { wasRow = row; hasChanged = true }
        let all = now?.seconds ?? 0
        part = all > 0 ? clamp(along / all) : 0
        let pixel = Int(part * Double(room))
        if pixel != wasPixel { wasPixel = pixel; hasChanged = true }
        return hasChanged
    }

    /// How far the words have to be up, so what's sung now is in the middle.
    private func place(_ position: Double) -> Double {
        guard let last = rows.last, let k = madeFor?.2 else { return 0 }
        if isTimed {
            let mine = rows.filter { $0.line == max(0, line) }
            guard let a = mine.first, let b = mine.last else { return 0 }
            return Double(a.y + b.y + 7 * k) / 2
        }
        // Nobody knows the times. Then it slides along with the song.
        return Double(last.y) * clamp(position / max(1, song?.seconds ?? 1))
    }

    /// Draws it with its top at `y`.
    func draw(on canvas: inout Canvas, x x0: Int, y top: Int, room: Int, size: CardSpec.Size, strong: UInt32, soft: UInt32, dark: UInt32, ink: UInt32, wrap: (String, Int) -> [String]) {
        let font = PixelFont.shared, h = Verse.height(size), k = Verse.scale(size)
        guard excuse.isEmpty else {
            let all = wrap(excuse, room), from = top + (h - all.count * 11) / 2
            for (n, l) in all.enumerated() { font.write(l, x0 + (room - font.width(l)) / 2, from + n * 11, soft, on: &canvas) }
            return
        }
        let view = top..<(top + h - 6), middle = top + (h - 6) / 2, shift = middle - Int(slide.rounded())
        for r in rows {
            let y = r.y + shift
            guard y + 9 * k > view.lowerBound, y < view.upperBound else { continue }
            // Further from the middle, it sinks into the card.
            let far = clamp(Double(abs(y + 4 * k - middle)) / Double(h / 2)), isNow = r.line == line
            let color = isNow ? strong : isTimed ? Color.mix(soft, ink, 0.25 + 0.55 * far) : Color.mix(strong, ink, 0.1 + 0.6 * far)
            font.write(r.text, x0, y, color, on: &canvas, scale: k, rows: view)
        }
        let end = top + h - 2
        for x in 0..<room { for d in 0..<2 { canvas.set(x0 + x, end + d, Double(x) < part * Double(room) ? strong : dark) } }
    }
}
