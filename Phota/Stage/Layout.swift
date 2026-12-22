import CoreGraphics

/// Where every tile goes: a plain grid of squares, on whole screen pixels so it stays razor sharp.
struct Layout: Equatable {
    /// From one tile to the next, and the tile itself without the gap.
    var pitch = 100.0, side = 96.0
    var columns = 1, rows = 0, count = 0
    /// The top left corner of the grid.
    var left = 0.0, top = 0.0
    /// How far you can scroll.
    var reach = 0.0

    init() {}

    /// `wanted` is the size of a tile. Without it, tiles are as big as they can be with everything on one screen.
    init(count: Int, area: CGRect, wanted: Double?, scale: Double) {
        self.count = count
        guard count > 0, area.width > 10, area.height > 10 else { return }
        func whole(_ v: Double) -> Double { (v * scale).rounded(.down) / scale }
        let everything = Layout.fit(count, area, scale)
        columns = everything
        if let wanted { columns = min(everything, max(1, Int(area.width / (wanted + Style.gap(wanted))))) }
        pitch = max(1 / scale, min(whole(area.width / Double(columns)), Style.largestTile + Style.gap(Style.largestTile)))
        side = pitch - Style.gap(pitch)
        // There's often room for a few more columns. Take what leaves the last row fullest.
        let most = max(columns, min(columns + 8, Int(area.width / pitch)))
        columns = (columns...most).max { Layout.fill(count, $0) < Layout.fill(count, $1) } ?? columns
        rows = (count + columns - 1) / columns
        let height = Double(rows) * pitch
        left = whole(area.midX - Double(min(columns, count)) * pitch / 2 + (pitch - side) / 2)
        reach = max(0, height - area.height)
        top = whole(area.minY + max(0, (area.height - height) / 2))
    }

    /// How full the last row is, from 0 to 1.
    private static func fill(_ count: Int, _ columns: Int) -> Double { count % columns == 0 ? 1 : Double(count % columns) / Double(columns) }

    /// The fewest columns that still show everything at once.
    private static func fit(_ count: Int, _ area: CGRect, _ scale: Double) -> Int {
        let largest = Style.largestTile + Style.gap(Style.largestTile)
        var columns = max(1, Int(area.width / largest))
        while columns < count {
            let pitch = (area.width / Double(columns) * scale).rounded(.down) / scale
            if Double((count + columns - 1) / columns) * min(pitch, largest) <= area.height { break }
            columns += 1
        }
        return columns
    }

    var fitsEverything: Bool { reach == 0 }

    /// The middle of a place in the grid.
    func center(_ slot: Int) -> CGPoint {
        CGPoint(x: left + (Double(slot % columns)) * pitch + side / 2, y: top + (Double(slot / columns)) * pitch + side / 2)
    }

    func slot(at p: CGPoint) -> Int? {
        let c = Int(((p.x - left) / pitch).rounded(.down)), r = Int(((p.y - top) / pitch).rounded(.down))
        guard c >= 0, c < columns, r >= 0, r < rows, r * columns + c < count else { return nil }
        return r * columns + c
    }
}
