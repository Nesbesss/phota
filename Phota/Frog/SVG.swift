import CoreGraphics
import Foundation

/// One coloured pixel of a drawing.
struct Pixel { var x: Int, y: Int; var color: UInt32 }

/// Reads an SVG as pixel art. Shapes are grouped by the id of the <g> they sit in, and every shape is
/// sampled at the middle of each whole unit. So it doesn't matter whether a pixel was drawn as a small
/// square, or a whole part was drawn as one outline.
final class PixelSVG: NSObject, XMLParserDelegate {
    private(set) var parts: [String: [Pixel]] = [:]
    private var groups: [String] = []

    init(data: Data) {
        super.init()
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
    }

    subscript(_ id: String) -> [Pixel] {
        guard let part = parts[id] else { fatalError("frog.svg has no group with the id \"\(id)\"") }
        return part
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        if name == "g" { groups.append(a["id"] ?? groups.last ?? ""); return }
        guard let id = groups.last, let color = PixelSVG.color(a["fill"]) else { return }
        func n(_ key: String) -> CGFloat { CGFloat(Double(a[key] ?? "") ?? 0) }
        let path: CGPath
        switch name {
        case "rect": path = CGPath(rect: CGRect(x: n("x"), y: n("y"), width: n("width"), height: n("height")), transform: nil)
        case "circle": path = CGPath(ellipseIn: CGRect(x: n("cx") - n("r"), y: n("cy") - n("r"), width: 2 * n("r"), height: 2 * n("r")), transform: nil)
        case "ellipse": path = CGPath(ellipseIn: CGRect(x: n("cx") - n("rx"), y: n("cy") - n("ry"), width: 2 * n("rx"), height: 2 * n("ry")), transform: nil)
        case "path": path = PixelSVG.path(a["d"] ?? "")
        default: return
        }
        let box = path.boundingBoxOfPath
        guard !box.isNull else { return }
        for y in Int(box.minY.rounded(.down))..<Int(box.maxY.rounded(.up)) {
            for x in Int(box.minX.rounded(.down))..<Int(box.maxX.rounded(.up)) where path.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) {
                parts[id, default: []].append(Pixel(x: x, y: y, color: color))
            }
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "g" { groups.removeLast() }
    }

    static func color(_ hex: String?) -> UInt32? {
        guard let hex, hex.hasPrefix("#"), hex.count == 7 else { return nil }
        return UInt32(hex.dropFirst(), radix: 16)
    }

    /// Path data: every command except elliptical arcs, absolute or relative.
    private static func path(_ d: String) -> CGPath {
        let path = CGMutablePath()
        var numbers: [CGFloat] = [], token = "", command: Character = " "
        var handle = CGPoint.zero

        func run() {
            let relative = command.isLowercase, kind = Character(command.lowercased())
            if kind == "z" { path.closeSubpath(); numbers = []; return }
            let size = ["m": 2, "l": 2, "h": 1, "v": 1, "c": 6, "s": 4, "q": 4, "t": 2][kind] ?? 0
            var i = 0
            while size > 0, i + size <= numbers.count {
                let v = Array(numbers[i..<(i + size)])
                let at = path.isEmpty ? .zero : path.currentPoint
                func p(_ j: Int) -> CGPoint { CGPoint(x: v[j] + (relative ? at.x : 0), y: v[j + 1] + (relative ? at.y : 0)) }
                let mirrored = CGPoint(x: 2 * at.x - handle.x, y: 2 * at.y - handle.y)
                switch kind {
                case "m": if i == 0 { path.move(to: p(0)) } else { path.addLine(to: p(0)) }; handle = p(0)
                case "l": path.addLine(to: p(0)); handle = p(0)
                case "h": handle = CGPoint(x: v[0] + (relative ? at.x : 0), y: at.y); path.addLine(to: handle)
                case "v": handle = CGPoint(x: at.x, y: v[0] + (relative ? at.y : 0)); path.addLine(to: handle)
                case "c": path.addCurve(to: p(4), control1: p(0), control2: p(2)); handle = p(2)
                case "s": path.addCurve(to: p(2), control1: mirrored, control2: p(0)); handle = p(0)
                case "q": path.addQuadCurve(to: p(2), control: p(0)); handle = p(0)
                default: path.addQuadCurve(to: p(0), control: mirrored); handle = mirrored
                }
                i += size
            }
            numbers = []
        }
        func endNumber() { if let v = Double(token) { numbers.append(CGFloat(v)) }; token = "" }

        for ch in d {
            if ch.isLetter, ch != "e", ch != "E" { endNumber(); run(); command = ch }
            else if ch == "-", !token.isEmpty, token.last != "e", token.last != "E" { endNumber(); token = "-" }
            else if ch == ".", token.contains(".") { endNumber(); token = "." }
            else if ch == " " || ch == "," || ch.isWhitespace { endNumber() }
            else { token.append(ch) }
        }
        endNumber(); run()
        return path
    }
}
