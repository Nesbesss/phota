import CoreGraphics
import Foundation
import simd

/// All the photos at once. Every tile is a little weight on a spring, so however you rearrange
/// the wall, everything flows to its new place.
final class Wall {
    /// How a tile looks, apart from where it is.
    private struct Face { var aspect: Float = 1, average: UInt32 = 0xFF808080, placeholder: UInt32 = 0xFF404040; var isVideo = false, isReady = false }

    // One entry per item in the library, in the same order.
    /// x, y, side, and how far its picture has developed (0 to 1). In points; y doesn't include scrolling.
    private var at: [SIMD4<Float>] = []
    private var speed: [SIMD4<Float>] = []
    private var faces: [Face] = []
    /// Its place in the grid, or -1 when it's not on the wall.
    private var slots: [Int32] = []
    /// When it is let go, on the wall's own clock. 0 when it already is.
    private var release: [Float] = []

    /// Which item is in each place of the grid.
    private(set) var order: [Int] = []
    private(set) var layout = Layout()
    private(set) var scroll = 0.0
    private var clock: Float = 0
    /// How tiles move: loose when they are thrown, tight when they're rearranged.
    private var feel = (response: 0.5, damping: 0.86)
    /// Where new tiles come from, and how big they are when they do.
    private var mouth: SIMD2<Float>?, born: Float = 0
    /// After a burst of tiny tiles, the photos appear in one sweep from top to bottom. This is when it starts.
    private var sweep: Float?
    private(set) var isMoving = false
    var isScrolling: Bool { stillFor < 0.18 || zoom != 1 }
    var isEmpty: Bool { order.isEmpty }

    /// Set while you pinch: everything grows around one point, like a map.
    private var zoom = 1.0, anchor = CGPoint.zero
    /// The tiles around the pointer swell up, so you can see what they are.
    private var bulge = Spring(0, response: 0.28)
    private(set) var pointer: CGPoint?
    private var center = CGPoint.zero, stillFor = 1.0
    private var throwing = Spring(0, response: 0.35), pull = 0.0

    /// The item that is open in the preview: its place on the wall stays empty.
    var open: Int?
    /// Reduce Motion: photos don't travel, they're simply in their new place.
    var calm = false
    /// While the frog dreams, the photos are a dark blur that ripples around it. When it wakes up, a ring runs over them
    /// and leaves them sharp: `awake` is how far that ring has come.
    struct Dream { var depth = 0.0, time = 0.0, middle = CGPoint.zero, awake = 0.0 }
    var dream = Dream()
    private var area = CGRect.zero, scale = 2.0
    private var wanted: Double?

    // MARK: What's on it

    func grow(to count: Int) {
        guard count > at.count else { return }
        let more = count - at.count
        at += Array(repeating: .zero, count: more)
        speed += Array(repeating: .zero, count: more)
        faces += Array(repeating: Face(), count: more)
        slots += Array(repeating: -1, count: more)
        release += Array(repeating: 0, count: more)
    }

    func show(_ i: Int, aspect: Float, average: UInt32, isVideo: Bool) {
        faces[i] = Face(aspect: aspect, average: average, placeholder: faces[i].placeholder, isVideo: isVideo, isReady: true)
        isMoving = true
    }

    func hasPicture(_ i: Int) -> Bool { faces[i].isReady }

    /// Puts these items on the wall, in this order. `keep` stays where it is on the screen if it can.
    func arrange(_ items: [Int], in area: CGRect, scale: Double, wanted: Double?, keep: (slot: Int, y: Double)? = nil) {
        self.area = area; self.scale = scale; self.wanted = wanted
        let old = scroll
        order = items
        layout = Layout(count: items.count, area: area, wanted: wanted, scale: scale)
        for i in slots.indices { slots[i] = -1 }
        let bands = Style.sunset.map(Color.packed), last = Double(bands.count) - 0.001
        for (slot, i) in items.enumerated() {
            slots[i] = Int32(slot)
            // The bands of the sunset run into each other with a dither, as on an old screen.
            let c = slot % layout.columns, r = slot / layout.columns
            let grain = Double([0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5][(r & 3) * 4 + (c & 3)]) / 16 - 0.47
            let height = Double(r) / Double(max(1, layout.rows - 1)) * last
            faces[i].placeholder = bands[Int(clamp(height + grain, 0, last))]
        }
        if let keep { scroll = clamp(layout.center(keep.slot).y - keep.y, 0, layout.reach) } else { scroll = clamp(scroll, 0, layout.reach) }
        let moved = Float(scroll - old), high = Float(area.maxY + Style.below), wide = Float(area.maxX + Style.margin)
        for (slot, i) in items.enumerated() {
            at[i].y += moved
            let c = layout.center(slot), goal = SIMD2(Float(c.x), Float(c.y)), way = SIMD2(at[i].x, at[i].y) - goal
            if calm { at[i] = SIMD4(goal.x, goal.y, Float(layout.side), at[i].w); speed[i] = .zero; continue }
            let y = at[i].y - Float(scroll), isAway = at[i].x < 0 || at[i].x > wide || y < 0 || y > high
            if at[i].z < 0.05 {
                (at[i].x, at[i].y, speed[i]) = (goal.x, goal.y, .zero)   // new here: it grows in its place
            } else if isAway, simd_length(way) > 700 {
                let near = goal + simd_normalize(way) * 700              // from far off the screen: only the last stretch
                (at[i].x, at[i].y) = (near.x, near.y)
            }
        }
        for i in at.indices where slots[i] < 0 { at[i].y += moved }
        throwing.jump(to: 0); pull = 0
        feel = (0.5, 0.86)
        mouth = nil
        sweep = nil
        isMoving = true
    }

    // MARK: Big moves

    /// The frog lets them all out. They fly up from its mouth and rain down into place.
    func burst(from mouth: CGPoint, over seconds: Double, height: Double) {
        self.mouth = SIMD2(Float(mouth.x), Float(mouth.y + scroll))
        born = Float(layout.side) * 0.3
        feel = (0.95, 0.74)
        sweep = layout.side < 44 ? clock + 1.5 : nil
        for (slot, i) in order.enumerated() {
            at[i] = .zero
            release[i] = clock + Float(seconds * seeded(slot, 5)) + 0.001
            let angle = (seeded(slot, 1) - 0.5) * 2.5, force = height * (2.0 + 2.6 * seeded(slot, 2))
            speed[i] = SIMD4(Float(sin(angle) * force * 1.15), Float(-cos(angle) * force), 0, 0)
        }
        isMoving = true
    }

    /// Dealt like cards, one after the other, from one place to where they belong.
    func deal(from tile: CGRect, over seconds: Double) {
        mouth = SIMD2(Float(tile.midX), Float(tile.midY + scroll)); born = Float(tile.width) * 0.6
        feel = (0.55, 0.8)
        sweep = nil
        for (slot, i) in order.enumerated() {
            at[i] = .zero
            // The first ones at an easy pace, the rest in a rush.
            release[i] = clock + Float(seconds * (1 - exp(-Double(slot) / 26)) + 0.1 * seeded(slot, 5)) + 0.001
            speed[i] = SIMD4(Float(seeded(slot, 1) - 0.5) * 900, -Float(400 + 900 * seeded(slot, 2)), 0, 0)
        }
        isMoving = true
    }

    /// Back into the frog, the nearest first.
    func swallow(at mouth: CGPoint) {
        self.mouth = SIMD2(Float(mouth.x), Float(mouth.y + scroll))
        feel = (0.34, 1)
        for i in order {
            let far = simd_distance(SIMD2(at[i].x, at[i].y), self.mouth!) / Float(max(area.width, area.height))
            release[i] = clock + 0.3 * far + 0.1 * Float(seeded(i))
            slots[i] = -2
        }
        order = []; layout.count = 0
        isMoving = true
    }

    /// No flying: they simply appear, from top to bottom.
    func appear() {
        for (slot, i) in order.enumerated() {
            let c = layout.center(slot)
            at[i] = SIMD4(Float(c.x), Float(c.y), 0, at[i].w)
            speed[i] = .zero
            release[i] = clock + 0.3 * Float(slot) / Float(order.count)
        }
        isMoving = true
    }

    // MARK: Moving around

    func scroll(by delta: Double, ended: Bool, momentum: Bool) {
        guard layout.reach > 0 else { return }
        stillFor = 0
        let free = scroll - delta, kept = clamp(free, 0, layout.reach)
        scroll = kept
        // Past the end the wall gives a little, and springs back.
        pull = ended || momentum || free == kept ? 0 : clamp(pull + (free - kept) * 0.35, -90, 90)
        throwing.goal = pull
        isMoving = true
    }

    func scroll(to slot: Int) {
        guard layout.reach > 0 else { return }
        let y = layout.center(slot).y - scroll
        if y < area.minY + layout.side / 2 || y > area.maxY - layout.side / 2 { scroll = clamp(layout.center(slot).y - area.midY, 0, layout.reach); isMoving = true }
    }

    func point(at p: CGPoint?) {
        guard p != pointer else { return }
        if pointer == nil, let p { center = middle(p) }
        pointer = p
        isMoving = true
    }

    /// The lens centres on the photo you point at, not on the pointer itself.
    private func middle(_ p: CGPoint) -> CGPoint {
        guard let slot = layout.slot(at: CGPoint(x: p.x, y: p.y + scroll)) else { return p }
        let c = layout.center(slot)
        return CGPoint(x: c.x, y: c.y - scroll)
    }

    func pinch(_ factor: Double, at p: CGPoint) {
        if zoom == 1 { anchor = p }
        stillFor = 0
        let side = layout.side
        zoom = clamp(zoom * factor, min(1, Layout(count: layout.count, area: area, wanted: nil, scale: scale).side / side) * 0.92, max(1, Style.largestTile / side) * 1.06)
        isMoving = true
    }

    /// Let go: the tiles find new rows for their new size. Returns that size.
    func endPinch() -> Double {
        let side = layout.side * zoom
        let z = Float(zoom), a = SIMD2(Float(anchor.x), Float(anchor.y + scroll))
        for i in at.indices {
            let p = a + (SIMD2(at[i].x, at[i].y) - a) * z
            at[i] = SIMD4(p.x, p.y, at[i].z * z, at[i].w)
        }
        zoom = 1
        return side
    }

    // MARK: Time

    func step(_ dt: Double) {
        // The lens steps aside while you scroll or pinch, and it isn't needed when the photos are big enough to see.
        stillFor += dt
        bulge.goal = pointer != nil && zoom == 1 && stillFor > 0.18 ? 1 - seg(layout.side, 34, 64, .easeInOut) : 0
        let wasBulging = bulge.value
        bulge.step(dt); throwing.step(dt)
        let aim = pointer.map(middle)
        if let aim { center = CGPoint(x: mix(aim.x, center.x, exp(-dt * 30)), y: mix(aim.y, center.y, exp(-dt * 30))) }
        let settling = abs(bulge.value - wasBulging) > 0.0005 || stillFor < 0.3 || !throwing.isSettled || (aim.map { hypot($0.x - center.x, $0.y - center.y) > 0.05 } ?? false)
        guard isMoving else { isMoving = settling; return }

        clock += Float(dt)
        let place = SpringStep(dt: dt, response: feel.response, damping: feel.damping), slow = SpringStep(dt: dt, response: feel.response * 1.18, damping: feel.damping)
        let grow = SpringStep(dt: dt, response: 0.4, damping: 0.9), develop = SpringStep(dt: dt, response: 0.8, damping: 1)
        func pack(_ p: SpringStep) -> (xx: SIMD4<Float>, xv: SIMD4<Float>, vx: SIMD4<Float>, vv: SIMD4<Float>) {
            func four(_ k: KeyPath<SpringStep, Double>) -> SIMD4<Float> { SIMD4(Float(p[keyPath: k]), Float(p[keyPath: k]), Float(grow[keyPath: k]), Float(develop[keyPath: k])) }
            return (four(\.xx), four(\.xv), four(\.vx), four(\.vv))
        }
        let even = pack(place), odd = pack(slow)
        let now = clock, side = Float(layout.side), mouth = mouth ?? .zero, born = born
        let hovered = layout.side >= 60 && zoom == 1 ? Int32(pointer.flatMap { layout.slot(at: CGPoint(x: $0.x, y: $0.y + scroll)) } ?? -9) : -9
        let left = Float(layout.left + layout.side / 2), top = Float(layout.top + layout.side / 2), pitch = Float(layout.pitch), columns = Int32(layout.columns)
        let shown = sweep.map { Int32(max(0, now - $0) / 1.1 * Float(order.count)) } ?? .max
        if shown >= order.count { sweep = nil }
        var energy: Float = 0, waiting = sweep != nil

        at.withUnsafeMutableBufferPointer { at in speed.withUnsafeMutableBufferPointer { speed in release.withUnsafeMutableBufferPointer { release in
            for i in 0..<at.count {
                let slot = slots[i]
                if release[i] > 0 {
                    if release[i] > now { waiting = true; if slot >= 0 { continue } } else {
                        release[i] = 0
                        if slot >= 0, at[i].z == 0, self.mouth != nil { at[i] = SIMD4(mouth.x, mouth.y, born, faces[i].isReady && slot < shown ? 1 : 0) }
                    }
                }
                var goal = SIMD4<Float>(at[i].x, at[i].y, 0, at[i].w)
                if slot >= 0 {
                    goal = SIMD4(left + Float(slot % columns) * pitch, top + Float(slot / columns) * pitch, slot == hovered ? side * 1.16 : side, faces[i].isReady && slot < shown ? 1 : 0)
                } else if slot == -2 {
                    if release[i] > 0 { continue }
                    goal = SIMD4(mouth.x, mouth.y, side * 0.2, at[i].w)
                    if simd_distance_squared(at[i], goal) < 400 { slots[i] = -1; at[i].z = 0; speed[i] = .zero; continue }
                } else if at[i].z < 0.05 { at[i].z = 0; speed[i] = .zero; continue }
                let c = i & 1 == 0 ? even : odd, d = at[i] - goal, v = speed[i]
                at[i] = goal + c.xx * d + c.xv * v
                speed[i] = c.vx * d + c.vv * v
                let e = d * d * SIMD4(1, 1, 1, 400) + v * v * 0.02
                energy = max(energy, e.max())
            }
        } } }
        isMoving = settling || waiting || energy > 0.02
        if !isMoving, hovered < 0 { snap() }
    }

    /// At rest, every tile sits exactly on its pixels.
    private func snap() {
        for (slot, i) in order.enumerated() where release[i] == 0 {
            let c = layout.center(slot)
            at[i] = SIMD4(Float(c.x), Float(c.y), Float(layout.side), faces[i].isReady ? 1 : 0)
            speed[i] = .zero
        }
    }

    // MARK: The screen

    var firstRow: Int { max(0, Int((scroll - layout.top) / layout.pitch)) }

    /// What you can see that has no picture yet, from top to bottom.
    func missing(_ most: Int) -> [Int] {
        let first = firstRow * layout.columns, last = min(order.count, (Int((scroll + area.maxY + Style.below - layout.top) / layout.pitch) + 1) * layout.columns)
        guard first < last else { return [] }
        return Array(order[first..<last].lazy.filter { [faces] in !faces[$0].isReady }.prefix(most))
    }

    /// The item at a point on the screen.
    func item(at p: CGPoint) -> Int? { layout.slot(at: CGPoint(x: p.x, y: p.y + scroll)).map { order[$0] } }

    func slot(of item: Int) -> Int? { item < slots.count && slots[item] >= 0 ? Int(slots[item]) : nil }

    /// Where an item is on the screen right now.
    func frame(of i: Int) -> CGRect? {
        guard slot(of: i) != nil else { return nil }
        let q = place(at[i], lens())
        return CGRect(x: Double(q.x - q.z / 2), y: Double(q.y - q.z / 2), width: Double(q.z), height: Double(q.z))
    }

    private struct Lens { var x, y, radius, power, zoom, ax, ay, scroll: Float }

    private func lens() -> Lens {
        let power = 1 + (max(1, 190 / layout.side) - 1) * bulge.value
        return Lens(x: Float(center.x), y: Float(center.y), radius: Float(max(200, min(260, layout.side * 9))), power: Float(power), zoom: Float(zoom),
                    ax: Float(anchor.x), ay: Float(anchor.y), scroll: Float(scroll + throwing.value))
    }

    /// From its place on the wall to its place on the screen (x, y, side): scrolled, zoomed, and bent by the lens.
    @inline(__always) private func place(_ t: SIMD4<Float>, _ l: Lens) -> SIMD3<Float> {
        let x = l.ax + (t.x - l.ax) * l.zoom, y = l.ay + (t.y - l.scroll - l.ay) * l.zoom, side = t.z * l.zoom
        let dx = x - l.x, dy = y - l.y, d2 = dx * dx + dy * dy
        guard l.power > 1.01, d2 < l.radius * l.radius else { return SIMD3(x, y, side) }
        // How far something at this distance from the middle ends up from it. Everything stays inside the circle.
        @inline(__always) func bent(_ r: Float) -> Float { let t = min(1, r / l.radius); return l.power * t / ((l.power - 1) * t + 1) * l.radius }
        let r = d2.squareRoot(), half = side / 2
        if r < half { let s = 2 * bent(half) / side; return SIMD3(l.x + dx * s, l.y + dy * s, side * s) }
        let out = bent(r) / r
        return SIMD3(l.x + dx * out, l.y + dy * out, min(bent(r + half) - bent(r - half), side * out))
    }

    /// Fills in everything the graphics card needs. `sharp` finds the bigger picture of an item, if one is loaded.
    func write(to out: UnsafeMutablePointer<Quad>, size: CGSize, sharp: (_ item: Int, _ pixels: Float) -> (picture: UInt32, sharpness: Float)) -> Int {
        let lens = lens(), w = Float(size.width), h = Float(size.height), dot = Float(scale)
        var n = 0, last: Quad?
        let under = pointer.flatMap { item(at: $0) }
        let depth = Float(dream.depth), heart = SIMD2(Float(dream.middle.x), Float(dream.middle.y)), time = Float(dream.time), awake = Float(dream.awake), ripple: Float = calm ? 0 : 1
        // So blurry that a photo is only a few blots. A small tile is one.
        let blurred = Float(clamp(log2(layout.side * zoom / 16).rounded(.down), 0, 3) + 0.95) / 7
        for i in 0..<at.count where at[i].z > 0.05 && i != open {
            var q = place(at[i], lens), asleep: Float = 0, glow: Float = 0
            if depth > 0 {
                let far = simd_distance(SIMD2(q.x, q.y), heart), inside = awake - far
                asleep = depth * (1 - simd_clamp(inside / 110, 0, 1))
                glow = sin(far / 43 - time * 2.7)
                q.z *= 1 - asleep * ripple * (0.23 - 0.23 * glow)
                if inside > 0 { q.z *= 1 + 0.55 * depth * ripple * exp(-inside / 130) * min(1, inside / 40) }
            }
            guard q.x + q.z / 2 > 0, q.x - q.z / 2 < w, q.y + q.z / 2 > 0, q.y - q.z / 2 < h else { continue }
            let face = faces[i], pixels = q.z * dot
            var quad = Quad(x: q.x, y: q.y, width: q.z, height: q.z, color: face.placeholder)
            quad.average = face.average
            quad.aspect = face.aspect
            quad.corner = Float(Style.step(Double(q.z)))
            quad.light = 1 - asleep * (0.40 - 0.16 * glow)
            if face.isReady, at[i].w > 0.01 {
                quad.detail = min(at[i].w, asleep > 0 ? 1 + (blurred - 1) * asleep : 1)
                quad.cell = UInt32(i) | (face.isVideo ? Quad.video : 0)
                if pixels > 72, asleep < 0.5 { (quad.sharp, quad.sharpness) = sharp(i, pixels) }
            }
            if i == under { last = quad; continue }
            out[n] = quad
            n += 1
        }
        if let last { out[n] = last; n += 1 }
        return n
    }
}
