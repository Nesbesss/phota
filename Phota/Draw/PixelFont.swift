import AppKit
import CoreText

/// Pixelify Sans at the one size where each square of a letter is exactly one pixel.
final class PixelFont {
    /// The dots of a letter. Row 0 is the top of a capital, row 6 stands on the line, 7 and 8 are tails.
    struct Glyph { var width: Int; var dots: [(x: Int, y: Int)] }

    /// Drawn by hand, because the font's own are hard to tell apart when they're small. The number is the first row.
    private static let redrawn: [Character: (Int, [String])] = [
        " ": (0, ["...."]),
        "e": (2, [".###.", "#...#", "#####", "#....", ".###."]),
        "1": (0, [".#.", "##.", ".#.", ".#.", ".#.", ".#.", "###"]),
        "2": (0, [".###.", "#...#", "....#", "...#.", "..#..", ".#...", "#####"]),
        "5": (0, ["#####", "#....", "####.", "....#", "....#", "#...#", ".###."]),
        "7": (0, ["#####", "....#", "...#.", "...#.", "..#..", "..#..", "..#.."]),
        "(": (0, [".#", "#.", "#.", "#.", "#.", "#.", ".#"]),
        ")": (0, ["#.", ".#", ".#", ".#", ".#", ".#", "#."]),
        "°": (0, ["###", "#.#", "###"]),
        "€": (0, ["..###", ".#...", "####.", ".#...", "####.", ".#...", "..###"]),
        "£": (0, ["..##.", ".#..#", ".#...", "###..", ".#...", ".#...", "#####"]),
        "→": (1, ["..#..", "...#.", "#####", "...#.", "..#.."]),
        "←": (1, ["..#..", ".#...", "#####", ".#...", "..#.."]),
        "↑": (0, ["..#..", ".###.", "#.#.#", "..#..", "..#..", "..#..", "..#.."]),
        "↓": (0, ["..#..", "..#..", "..#..", "..#..", "#.#.#", ".###.", "..#.."]),
        "·": (3, ["##", "##"]),
        "•": (2, ["###", "###", "###"]),
        "×": (1, ["#...#", ".#.#.", "..#..", ".#.#.", "#...#"]),
        "−": (3, ["#####"]),
        "–": (3, ["#####"]),
        "—": (3, ["#######"]),
        "…": (6, ["#.#.#"]),
        "½": (0, ["#....#", "#...#.", "#..#..", "#.#.##", "..#..#", ".#..#.", "#..###"]),
        "⌘": (0, ["##...##", "#.#.#.#", ".#####.", "..#.#..", ".#####.", "#.#.#.#", "##...##"]),
        "⌥": (1, ["###.###", "..#....", "...#...", "....#..", "....###"]),
        "⌃": (0, ["..#..", ".#.#.", "#...#"]),
    ]

    static let shared = PixelFont()
    private var known: [Character: Glyph] = [:]
    private let font: CTFont

    private init() {
        let url = Bundle.main.url(forResource: "PixelifySans", withExtension: "ttf") ?? URL(filePath: ProcessInfo.processInfo.environment["PHOTA_FONT"] ?? "")
        let base = (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first
        // Its grid is 11 squares to the em.
        font = base.map { CTFontCreateWithFontDescriptor($0, 11, nil) } ?? NSFont.monospacedSystemFont(ofSize: 11, weight: .bold) as CTFont
    }

    subscript(_ c: Character) -> Glyph {
        if let g = known[c] { return g }
        let g = draw(c)
        known[c] = g
        return g
    }

    func width(_ text: String) -> Int { text.reduce(0) { $0 + self[$1].width } - (text.isEmpty ? 0 : 1) }

    /// Writes the text with its top left at (x, y). `rows` and `columns` cut off what shouldn't show. Returns where the next letter would go.
    @discardableResult
    func write(_ text: String, _ x: Int, _ y: Int, _ color: UInt32, on canvas: inout Canvas, rows: Range<Int> = -9999..<9999, columns: Range<Int> = -9999..<9999) -> Int {
        var x = x
        for c in text {
            let g = self[c]
            for d in g.dots where rows.contains(y + d.y) && columns.contains(x + d.x) { canvas.set(x + d.x, y + d.y, color) }
            x += g.width
        }
        return x
    }

    /// Draws a letter once and remembers which pixels it hit.
    private func draw(_ c: Character) -> Glyph {
        if let (top, rows) = PixelFont.redrawn[c] {
            return Glyph(width: rows[0].count + 1, dots: rows.enumerated().flatMap { y, row in row.enumerated().filter { $1 == "#" }.map { (x: $0.offset, y: top + y) } })
        }
        let w = 32, h = 20, line = 13
        var gray = [UInt8](repeating: 0, count: w * h)
        var utf = Array(String(c).utf16), ids = [CGGlyph](repeating: 0, count: utf.count)
        let own = CTFontGetGlyphsForCharacters(font, &utf, &ids, utf.count)
        let text = CTLineCreateWithAttributedString(NSAttributedString(string: String(c), attributes: [.font: font, .foregroundColor: NSColor.white]))
        let advance = CTLineGetTypographicBounds(text, nil, nil, nil)
        gray.withUnsafeMutableBytes { bytes in
            let ctx = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            // Its squares start a bit over half a pixel in. Letters it doesn't have come from another font, which needs smoothing to be readable.
            ctx.setShouldAntialias(!own)
            ctx.textPosition = CGPoint(x: own ? 0.45 : 1, y: Double(h - line) + (own ? 0.14 : 0))
            CTLineDraw(text, ctx)
        }
        var dots: [(Int, Int)] = []
        for y in 0..<h { for x in 0..<w where gray[y * w + x] > 105 { dots.append((x - 1, y - line + 7)) } }
        return Glyph(width: max(1, Int(advance)), dots: dots)
    }
}
