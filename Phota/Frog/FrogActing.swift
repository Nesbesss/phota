import CoreGraphics
import Foundation

/// The frog as an actor. It always breathes, looks around and blinks; moves play on top of that.
/// Nothing here draws: it turns the time into a `Pose`.
final class Frog {
    enum Move: Equatable { case blink, croak, hop, strike, gulp, inhale, hold, burst, spit, no, trance, wake, snatch, listen }

    /// How each move is timed, in ms.
    enum Beat {
        static let hop = (crouch: 130.0, leave: 190.0, touch: 560.0, end: 840.0)
        static let strike = (open: 50.0, shoot: 60.0, hit: 125.0, pull: 160.0, home: 255.0, end: 320.0)
        static let gulp = 340.0, blink = 300.0, croak = 1150.0, no = 900.0, burst = 1500.0, spit = 640.0, wake = 760.0
        /// Its tongue grabs a whole record.
        static let snatch = (open: 90.0, shoot: 100.0, hit: 200.0, pull: 270.0, home: 520.0, end: 600.0)
        /// When its eyes are shut for good, and when it lets go of the ground.
        static let trance = (shut: 1700.0, rise: 1500.0, up: 3400.0)
    }

    private(set) var art: FrogArt
    private(set) var now = 0.0
    private var playing: [(move: Move, start: Double)] = []

    /// Where it sits: the point under its feet, and the size of one of its pixels, in screen points.
    private(set) var ground = CGPoint.zero
    private(set) var size = 1.0
    private var from = (ground: CGPoint.zero, size: 1.0), to = (ground: CGPoint.zero, size: 1.0)
    private(set) var hopHeight = 0.0

    private var eyeX = Spring(0.2, response: 0.22), eyeY = Spring(0.4, response: 0.22)
    /// 1 when it is excited: the pointer is on it, or it's hunting.
    var alert = Spring(0, response: 0.3)
    var fat = Spring(0, response: 0.4, damping: 0.6)
    private var aim = 0.0
    private var nextBlink = 1700.0, nextCroak = 6000.0, idleSeed = 0
    private var lastStir = 0.0

    /// Called when a move starts, and when the feet touch the ground after a hop.
    var onMove: (Move) -> Void = { _ in }, onLand: () -> Void = {}
    /// Called when it croaks because nobody pays attention.
    var onCroak: () -> Void = {}
    /// Reduce Motion: a still frog that only looks and blinks.
    var calm = false

    init(art: FrogArt) { self.art = art; self.art.paint(looks.skin); fit.jump(to: 1); self.art.age = Growth.shown }

    /// The colour and the outfit you chose for it. A new outfit falls on its head.
    private var looks = Looks.now, fit = Spring(0, response: 0.36, damping: 0.5)
    private func dress() {
        if Looks.now.skin != looks.skin { art.paint(Looks.now.skin) }
        if Looks.now.outfit != looks.outfit { fit.jump(to: calm ? 1 : 0); fit.goal = 1 }
        looks = Looks.now
    }

    /// It's growing: from what, to what, and since when. You hear when it's done.
    private var turning: (from: Growth.Age, to: Growth.Age, start: Double)?
    var onGrown: (Growth.Age) -> Void = { _ in }, onTurn: () -> Void = {}
    var isTurning: Bool { turning != nil }
    private func grow() {
        if turning == nil, art.age != Growth.shown {
            guard !calm else { art.age = Growth.shown; return onGrown(art.age) }
            // Not in the middle of a jump, or with something in its mouth.
            guard !isPlaying(.hop), !isAloft, tongue == 0, fat.value < 0.05 else { return }
            turning = (art.age, Growth.shown, now); onTurn()
        }
        guard let t = turning else { return }
        let ms = now - t.start
        // Back and forth, quicker and quicker, and then it stays.
        art.isFlash = ms > 150 && ms < 1750
        art.age = ms < 350 ? t.from : ms > 1500 ? t.to : Int(pow((ms - 350) / 1150, 1.7) * 11) % 2 == 0 ? t.from : t.to
        if ms > 1750 { turning = nil; art.isFlash = false; art.age = t.to; play(.wake); onGrown(t.to) }
    }

    func place(at point: CGPoint, size: Double) {
        ground = point; self.size = size
        from = (point, size); to = (point, size)
        isAloft = false
    }

    /// Whatever it sits on moves a little, and it moves along.
    func follow(_ y: Double) { if !isPlaying(.hop), !isAloft { ground.y = y } }
    /// Or a lot, because you're dragging it around.
    func ride(_ p: CGPoint) {
        guard !isPlaying(.hop), !isAloft else { return }
        sway.speed -= (p.x - ground.x) * 5
        ground = p; from.ground = p; to.ground = p
    }

    /// Drift through the air, wherever the dream goes. It stays up there until it hops down.
    func float(at point: CGPoint, size: Double) { place(at: point, size: size); isAloft = true }
    private(set) var isAloft = false

    /// How far it is in a little hop over the time line, 0 to 1, and how long it has been sitting since the last one.
    var leap = 0.0, rest = 1.0
    /// It swings when you carry it around.
    var sway = Spring(0, response: 0.45, damping: 0.28)

    /// Music: how much it dances, how many beats there have been, and what it's wearing.
    var groove = Spring(0, response: 0.7), beat = 0.0
    var phones = Spring(0, response: 0.34, damping: 0.5), shades = Spring(0, response: 0.42, damping: 0.45)
    /// Somewhere it reaches for with its hand.
    var hand: CGPoint?
    /// Your voice, 0 to 1. Its throat moves along while it listens.
    var voice = 0.0
    /// Which dance it does. It's another one every eight beats, and every song has its own order.
    enum Dance: CaseIterable { case nod, sway, bounce, arms, sing, steps }
    var tune = 0
    var dance: Dance { let n = Int(beat) / 8; return n == 0 ? .nod : Dance.allCases[Int(seeded(n + tune * 31, 5) * 6) % 6] }
    /// Its mouth is open right now, because it's singing.
    var isSinging: Bool { groove.value > 0.5 && dance == .sing }

    /// It holds something up for you: a photo, or a parcel.
    var isLifting = false

    /// A job. It has something to wear for most of them.
    enum Job: CaseIterable {
        case thinking, searching, reading, surfing, building, writing, asking, sleeping, conjuring, watching, hiding, shooting, carrying
        var hat: String? { switch self { case .searching: "detective"; case .reading: "spectacles"; case .surfing: "snorkel"; case .building: "helmet"; case .sleeping: "nightcap"; case .conjuring: "tophat"; case .watching: "spectacles"; default: nil } }
    }
    var job: Job? { didSet { if job != oldValue { started = now; lastStir = now; for j in Job.allCases { hats[j]?.goal = j == job ? 1 : 0 } } } }
    private var started = 0.0, hats = Dictionary(uniqueKeysWithValues: Job.allCases.filter { $0.hat != nil }.map { ($0, Spring(0, response: 0.36, damping: 0.5)) })
    /// It just saw something, and writes it down.
    var jots = -9000.0
    func jot() { jots = now }
    /// Its mouth moves while its words appear.
    var isTalking = false
    private var chatter = Spring(0, response: 0.16)
    /// Called when the hammer comes down.
    var onHit: () -> Void = {}
    private static let swing = 620.0

    // MARK: Direction

    func play(_ move: Move) { stop(move); playing.append((move, now)); lastStir = now; onMove(move) }
    func stop(_ move: Move) { playing.removeAll { $0.move == move } }
    func isPlaying(_ move: Move) -> Bool { playing.contains { $0.move == move } }
    func time(in move: Move) -> Double? { playing.first { $0.move == move }.map { now - $0.start } }

    /// Hop on the spot, or to somewhere else.
    func hop(to point: CGPoint? = nil, size newSize: Double? = nil, height: Double) {
        if calm { return place(at: point ?? ground, size: newSize ?? size) }
        from = (ground, size)
        to = (point ?? to.ground, newSize ?? to.size)
        hopHeight = height
        isAloft = false
        play(.hop)
    }

    /// `side` is where the prey is: -1 left, 1 right.
    func strike(side: Double) { aim = side; play(.strike) }

    /// Follow a point on the screen, or look ahead when there is nothing to see.
    func look(at point: CGPoint?) {
        guard let point else { eyeX.goal = 0.2; eyeY.goal = 0.4; return }
        let dx = (point.x - ground.x) / size, dy = (point.y - ground.y) / size + 11
        let far = max(0.01, (dx * dx + dy * dy).squareRoot())
        eyeX.goal = clamp(dx / far * 1.5, -1, 1)
        eyeY.goal = clamp(dy / far * 1.5, -1, 1)
        lastStir = now
    }

    // MARK: Time

    func step(_ dt: Double) {
        now += dt * 1000
        if looks != Looks.now { dress() }
        grow()
        fit.step(dt)
        eyeX.step(dt); eyeY.step(dt); alert.step(dt); fat.step(dt); sway.step(dt); groove.step(dt); phones.step(dt); shades.step(dt)
        for j in hats.keys { hats[j]!.step(dt) }
        chatter.goal = isTalking ? 1 : 0; chatter.step(dt)
        if job == .building, !calm { let t = now - started - 400, k = Frog.swing; if t > 0, (t / k - 0.62).rounded(.down) != ((t - dt * 1000) / k - 0.62).rounded(.down) { onHit() } }

        if let t = time(in: .hop) {
            let k = clamp((t - Beat.hop.leave) / (Beat.hop.touch - Beat.hop.leave))
            ground = CGPoint(x: mix(from.ground.x, to.ground.x, k), y: mix(from.ground.y, to.ground.y, k))
            size = mix(from.size, to.size, k)
            if t >= Beat.hop.touch, t - dt * 1000 < Beat.hop.touch { onLand() }
        }
        playing.removeAll { move, start in
            let length = switch move {
            case .blink: Beat.blink
            case .croak: Beat.croak
            case .hop: Beat.hop.end
            case .strike: Beat.strike.end
            case .gulp: Beat.gulp
            case .no: Beat.no
            case .burst: Beat.burst
            case .spit: Beat.spit
            case .wake: Beat.wake
            case .snatch: Beat.snatch.end
            case .inhale, .hold, .trance, .listen: Double.infinity
            }
            return now - start > length
        }

        // Left alone, it blinks every few seconds and croaks now and then. The gaps are uneven, but not random.
        if now > nextBlink {
            idleSeed += 1
            if !isPlaying(.hold), !isPlaying(.burst), !isPlaying(.inhale), !isPlaying(.trance) { play(.blink) }
            nextBlink = now + (seeded(idleSeed, 1) > 0.78 ? 380 : 2200 + 2600 * seeded(idleSeed))
        }
        if now > nextCroak {
            idleSeed += 1
            if playing.isEmpty, !calm, groove.goal == 0 { play(.croak); onCroak() }
            nextCroak = now + 8000 + 8000 * seeded(idleSeed, 2)
        }
    }

    /// How far the tongue is out, 0 to 1.
    var tongue: Double {
        if let t = time(in: .snatch) { let b = Beat.snatch; return t < b.pull ? seg(t, b.shoot, b.hit) : 1 - seg(t, b.pull, b.home, .easeIn) }
        guard let t = time(in: .strike) else { return 0 }
        let b = Beat.strike
        return t < b.pull ? seg(t, b.shoot, b.hit) : 1 - seg(t, b.pull, b.home, .easeIn)
    }

    // MARK: Acting

    func pose() -> Pose {
        var p = Pose()
        let live = calm ? 0.0 : 1.0

        // Idle life. The breath dips the head by one pixel, off the beat of everything else.
        p.stretch = 1 - 0.058 * (0.5 - 0.5 * cos(now / 2600 * .pi * 2)) * live * (1 - 0.8 * alert.value) + 0.045 * alert.value * live
        p.lookX = eyeX.value
        p.lookY = eyeY.value
        p.fat = clamp(fat.value, 0, 1.15)
        // Nobody around: it nods off. Any movement wakes it.
        p.lids = 0.4 * seg(now, lastStir + 14000, lastStir + 15500, travel) * (1 - clamp(alert.value))

        p.tail = now / (isAloft || isPlaying(.hop) ? 60 : 210) * live; p.wag = 1 + 0.6 * clamp(alert.value)
        p.lifts = isLifting
        p.inAir = isAloft || (leap > 0.06 && leap < 0.94)
        p.stretch *= (1 + 0.12 * sin(leap * .pi)) * (1 - 0.17 * max(0, 1 - rest / 0.13) * live)
        p.lean += clamp(sway.value, -24, 24) * live
        p.phones = clamp(phones.value, 0, 1.06); p.shades = clamp(shades.value, 0, 1.06)
        func close(_ k: Double) { p.lids = mix(p.lids, 1, k) }
        func open(_ k: Double) { p.lids *= 1 - k }
        if groove.value > 0.01, !isPlaying(.hop), !isAloft { groove(&p, groove.value * live) }
        for (j, k) in hats where k.value > 0.05 { p.hats.append((j.hat!, clamp(k.value, 0, 1.06))) }
        // What it wears for a job goes before what you gave it.
        if looks.outfit == .shades { p.shades = max(p.shades, clamp(fit.value, 0, 1.06)) }
        if looks.outfit == .phones { p.phones = max(p.phones, clamp(fit.value, 0, 1.06)) }
        if let hat = looks.outfit.hat, p.hats.isEmpty { p.hats.append((hat, clamp(fit.value, 0, 1.06))) }
        if let job, !isPlaying(.hop), !isAloft { work(job, &p, live) }
        if chatter.value > 0.05 {
            // Uneven, the way people talk.
            let n = Int(now / 85), open = seeded(n, 4)
            p.mouth = max(p.mouth, chatter.value * (open > 0.3 ? 0.2 + 0.35 * open : 0) * (calm ? 0.5 : 1))
            p.stretch *= 1 + 0.03 * wave(now, 340) * chatter.value * live
            p.lean += 2.5 * wave(now, 1300) * chatter.value * live
        }

        p.throat = max(p.throat, voice * live)

        for (move, start) in playing {
            let t = now - start
            switch move {
            case .blink:
                close(t < 130 ? seg(t, 0, 90, travel) : 1 - seg(t, 130, Beat.blink))

            case .croak:
                p.throat = flow(t, [(0, 0), (240, 1), (330, 0.7), (430, 1), (530, 0.7), (640, 1), (760, 0.85), (Beat.croak, 0)]) * live
                close(0.45 * seg(t, 80, 260) * (1 - seg(t, 820, 1080)))

            case .hop:
                let b = Beat.hop
                p.stretch *= flow(t, [(0, 1), (b.crouch, 0.77), (b.leave + 30, 1.16), (380, 1.04), (b.touch - 30, 1.10), (b.touch + 35, 0.76), (690, 1.05), (b.end, 1)])
                let k = clamp((t - b.leave) / (b.touch - b.leave))
                p.lift = hopHeight / size * 4 * k * (1 - k)
                p.inAir = t > b.leave + 20 && t < b.touch - 40
                p.lean += 6 * flow(t, [(0, 0), (b.leave, 1), (b.touch, -0.5), (b.end, 0)]) * clamp((to.ground.x - from.ground.x) / 200, -1, 1)
                close(seg(t, b.touch - 10, b.touch + 40) * (1 - seg(t, b.touch + 80, b.touch + 200)))

            case .strike:
                let b = Beat.strike
                p.stretch *= flow(t, [(0, 1), (b.open, 0.92), (b.hit, 1.10), (b.pull, 1.08), (b.home, 0.96), (b.end, 1)])
                p.lean += 12 * aim * flow(t, [(0, 0), (b.open, -0.3), (b.hit, 1), (b.pull, 1), (b.home, 0.2), (b.end, 0)])
                p.mouth = max(p.mouth, flow(t, [(0, 0), (b.open, 0.4), (b.hit, 0.62), (b.pull, 0.6), (b.home, 0.4), (b.end, 0)]))
                p.tongueOut = tongue > 0.01
                p.lookX = mix(p.lookX, aim > 0 ? 1 : -1, seg(t, 0, b.open))
                open(seg(t, 0, b.open))

            case .gulp:
                p.sink = flow(t, [(0, 0), (90, 1), (210, 1), (Beat.gulp, 0)])
                p.throat = max(p.throat, flow(t, [(0, 0), (100, 0.4), (200, 0.3), (320, 0), (Beat.gulp, 0)]))
                p.stretch *= flow(t, [(0, 1), (110, 0.90), (230, 1.05), (Beat.gulp, 1)])
                close(flow(t, [(0, 0), (80, 1), (200, 1), (320, 0), (Beat.gulp, 0)]))

            case .inhale:
                // Everything at once: the mouth as wide as it goes, and the whole body behind it.
                let k = seg(t, 0, 140)
                p.mouth = max(p.mouth, k * (0.92 + 0.08 * wave(t, 110) * live))
                p.stretch *= mix(1, 1.07, k)
                p.lean += 3.2 * wave(t, 170) * k * live
                p.lookX = mix(p.lookX, wave(t, 420), k * live)
                p.lookY = mix(p.lookY, -0.6, k)
                open(k)

            case .hold:
                // Full: the cheeks fill, it sinks into itself and starts to shake.
                let k = seg(t, 0, 380)
                p.cheeks = k
                p.stretch *= mix(1, 0.88, k)
                p.lean += 4.4 * wave(t, 96) * seg(t, 180, 560, .easeIn) * live

            case .burst:
                let blow = seg(t, 0, 80) * (1 - seg(t, 1080, 1330, travel))
                p.cheeks = max(p.cheeks, 1 - seg(t, 90, 240))
                p.mouth = max(p.mouth, blow * (0.90 + 0.10 * wave(t, 130) * live))
                p.stretch *= flow(t, [(0, 0.88), (90, 1.22), (260, 1.10), (1080, 1.08), (1330, 0.90), (1430, 1.05), (Beat.burst, 1)])
                p.lean += 3.6 * wave(t, 150) * blow * live
                p.lookY = mix(p.lookY, -1, blow)
                close(seg(t, 1290, 1360) * (1 - seg(t, 1400, Beat.burst)))

            case .spit:
                // A small burst: a dip, and then it leans back and lets go.
                p.mouth = max(p.mouth, flow(t, [(0, 0), (70, 0.3), (150, 1), (440, 0.9), (560, 0), (Beat.spit, 0)]))
                p.stretch *= flow(t, [(0, 1), (70, 0.80), (170, 1.18), (440, 1.08), (560, 0.92), (Beat.spit, 1)])
                p.lookY = mix(p.lookY, -1, seg(t, 40, 140) * (1 - seg(t, 440, 560)))

            case .trance:
                // The eyes get heavy, open once more, and close. Then it's gone: nothing in its body holds on to anything.
                let b = Beat.trance, up = seg(t, b.rise, b.up, travel) * live
                p.lids = max(p.lids, flow(t, [(0, 0), (300, 0.75), (620, 0.25), (1050, 0.8), (1300, 0.6), (b.shut, 1)]))
                p.lookY = mix(p.lookY, 1, seg(t, 0, b.shut))
                p.stretch *= 1 + 0.07 * wave(t, 3400) * up
                p.lean += 9 * wave(t, 6100) * up
                p.throat = max(p.throat, up * (0.40 + 0.34 * wave(t, 3400, 0.25)))

            case .wake:
                p.stretch *= mix(1, flow(t, [(0, 1), (90, 1.24), (240, 1.12), (420, 0.94), (600, 1.03), (Beat.wake, 1)]), live)
                p.mouth = max(p.mouth, flow(t, [(0, 0), (90, 0.5), (300, 0.4), (520, 0), (Beat.wake, 0)]))
                p.lookY = mix(p.lookY, 0, 1 - seg(t, 400, Beat.wake))
                open(1)

            case .snatch:
                let b = Beat.snatch
                p.stretch *= flow(t, [(0, 1), (b.open, 0.88), (b.hit, 1.12), (b.pull, 1.10), (b.home, 0.9), (b.end, 1)])
                p.lean += 14 * aim * flow(t, [(0, 0), (b.open, -0.4), (b.hit, 1), (b.pull, 1), (b.home, -0.3), (b.end, 0)])
                p.mouth = max(p.mouth, flow(t, [(0, 0), (b.open, 0.5), (b.hit, 0.7), (b.pull, 0.8), (b.home - 60, 1), (b.home, 0.8), (b.end, 0)]))
                p.tongueOut = tongue > 0.01
                p.lookX = mix(p.lookX, aim > 0 ? 1 : -1, seg(t, 0, b.open))
                p.lookY = mix(p.lookY, 1, seg(t, 0, b.open))
                open(seg(t, 0, b.open))

            case .listen:
                // A hand on its headphones, the head to one side, and its eyes go looking for the song.
                let k = seg(t, 120, 420)
                p.armRight = p.armRight || t > 180
                p.lean += (7 + 3 * wave(t, 1500)) * k * live
                p.lookX = mix(p.lookX, wave(t, 1100), k)
                p.lookY = mix(p.lookY, -0.8, k)
                close(0.34 * k)

            case .no:
                let side = flow(t, [(0, 0), (110, -1), (290, 1), (470, -1), (650, 1), (Beat.no, 0)])
                p.lean += 7 * side
                p.lookX = side
                close(0.5 * seg(t, 0, 120) * (1 - seg(t, 700, Beat.no)))
            }
        }
        return p
    }

    /// At work. The hat has to be on before it really starts.
    private func work(_ job: Job, _ p: inout Pose, _ live: Double) {
        let t = now - started, k = seg(t, 120, 420) * live
        let isOn = t > 260
        switch job {
        case .thinking:
            p.lookX = mix(p.lookX, 0.8 * wave(t, 3600), seg(t, 0, 200)); p.lookY = mix(p.lookY, -1, seg(t, 0, 200))
            p.lean += 4 * wave(t, 3600) * k
            p.throat = max(p.throat, 0.35 * (0.5 + 0.5 * wave(t, 900)) * k)
        case .searching:
            // Along the ground with a magnifying glass, there and back.
            let s = wave(t, 2300)
            p.slide += 4 * s * k; p.lean += 9 * wave(t, 2300, 0.14) * k
            p.lookX = mix(p.lookX, s, k); p.lookY = mix(p.lookY, 0.7, k)
            if isOn { p.holds.append(("lens", 0, 0)) }
        case .reading:
            // Its eyes go along the line, and jump back. After four lines it turns the page.
            let line = t / 760, part = line - line.rounded(.down)
            p.lookX = part < 0.86 ? mix(-1, 1, part / 0.86) : 1 - 2 * (part - 0.86) / 0.14
            p.lookY = 1
            p.stretch *= 1 - 0.04 * k
            if isOn { p.holds.append(("book", 0, Int(line) % 4 == 3 && part > 0.7 ? -1 : 0)) }
        case .surfing:
            p.lift += (4 + 2.4 * wave(t, 1700)) * k
            p.lean += 9 * wave(t, 2100) * k; p.slide += 2 * wave(t, 2900) * k
            if k > 0.6 { p.inAir = Int(t / 260) % 2 == 0 }
            p.lookX = mix(p.lookX, wave(t, 2900), k)
        case .building:
            let s = max(0, t - 400) / Frog.swing, part = s - s.rounded(.down), isDown = part > 0.62 && t > 400
            if isOn { p.holds.append((isDown && live > 0 ? "hammer-down" : "hammer-up", 0, 0)) }
            p.stretch *= mix(1, isDown ? 0.88 : 1.05, k)
            p.lean += (isDown ? 7 : -5) * k
            p.lookX = mix(p.lookX, 1, k); p.lookY = mix(p.lookY, isDown ? 1 : -0.4, k)
        case .writing:
            let n = Int(t / 110) % 6
            if isOn { p.holds.append(("pad", 0, 0)); p.holds.append(("pencil", [0, -1, -1, -2, -3, -1][n], [0, 0, 1, 0, 1, 0][n])) }
            p.lookX = mix(p.lookX, 0.2, k); p.lookY = mix(p.lookY, 1, k)
            p.lean += 2 * wave(t, 660) * k
        case .asking:
            // A finger up: may I?
            if isOn { p.armRight = true }
            p.stretch *= 1 + 0.05 * k
            p.lean += 3 * wave(t, 1500) * k
        case .conjuring:
            // Twice with the wand, and there are the sparks.
            let part = (t / 1100).truncatingRemainder(dividingBy: 1), isDown = part > 0.30 && part < 0.52 || part > 0.74 && part < 0.9
            if isOn {
                p.holds.append((isDown ? "wand-down" : "wand-up", 0, 0))
                if live > 0 { p.holds.append((isDown ? "spark-c" : part < 0.3 && Int(t / 140) % 2 == 0 || part > 0.9 ? "spark-a" : "spark-b", 0, 0)) }
            }
            p.lean += (isDown ? 6 : -4) * k
            p.stretch *= mix(1, isDown ? 0.94 : 1.05, k)
            p.lookX = mix(p.lookX, 1, k); p.lookY = mix(p.lookY, isDown ? 0.6 : -1, k)
        case .watching:
            // It follows your pointer, with a pad in its hand. When it saw something, the pencil goes.
            let since = now - jots, n = Int(since / 90) % 6
            if isOn { p.holds.append(("pad", 0, 0)); p.holds.append(since < 900 ? ("pencil", [0, -1, -1, -2, -3, -1][n], [0, 0, 1, 0, 1, 0][n]) : ("pencil", 2, -1)) }
            if since < 900 { p.lookX = mix(p.lookX, 0.2, k); p.lookY = 1 }
        case .shooting:
            // Click!
            p.holds.append(("camera", 0, 0))
            p.lean += 3 * wave(t, 900) * k
            p.stretch *= 1 - 0.10 * flow(t, [(0, 0), (90, 1), (260, 0), (900, 0)]) * live
        case .carrying:
            p.holds.append(("parcel", 0, 0))
            p.lookX = mix(p.lookX, 0.2, k * 0.5); p.lookY = mix(p.lookY, wave(t, 2600) > 0.4 ? 1 : -0.2, k)
            p.stretch *= 1 + 0.03 * wave(t, 1300) * k
        case .hiding:
            if isOn { p.holds.append(("cover", 0, 0)) }
            p.lids = max(p.lids, seg(t, 0, 200))
            p.lean += 2 * wave(t, 1900) * k
            p.stretch *= 1 - 0.05 * k
        case .sleeping:
            p.lids = max(p.lids, seg(t, 0, 900))
            p.stretch *= 1 - 0.05 * (0.5 + 0.5 * wave(t, 3800)) * live
            p.throat = max(p.throat, 0.4 * (0.5 + 0.5 * wave(t, 3800)) * live)
        }
    }

    /// Dancing. Its knees give on every beat, and the rest depends on the dance.
    private func groove(_ p: inout Pose, _ g: Double) {
        let n = Int(beat), b = beat - Double(n), left = n % 2 == 0 ? -1.0 : 1.0
        p.stretch *= 1 + g * flow(b, [(0, -0.13), (0.28, 0.05), (0.72, 0.02), (1, -0.13)])
        p.lookX = mix(p.lookX, 0.3 * left, g); p.lookY = mix(p.lookY, 0.2, g)
        switch dance {
        case .nod:
            p.lean += 5 * left * g * flow(b, [(0, -0.6), (0.3, 1), (1, 0.6)])
            p.lids = max(p.lids, 0.34 * g)
        case .sway:
            let s = sin(beat * .pi)
            p.lean += 11 * s * g; p.slide += 2 * s * g
            p.lids = max(p.lids, (n / 2 % 4 < 2 ? 1 : 0.34) * g)
        case .bounce:
            p.lift += 6 * 4 * b * (1 - b) * g
            if g > 0.6, b > 0.16, b < 0.86 { p.inAir = true }
        case .arms:
            p.lean += 6 * left * g * flow(b, [(0, 0), (0.25, 1), (1, 0.7)])
            if g > 0.6 { p.armLeft = left < 0 || n % 8 > 5; p.armRight = left > 0 || n % 8 > 5 }
            if n % 8 > 5 { p.lift += 3 * 4 * b * (1 - b) * g }
        case .sing:
            // Two beats of song, and a breath.
            let k = n % 4 < 3 ? flow(b, [(0, 0.15), (0.2, 0.9), (0.6, 0.7), (1, 0.15)]) : flow(b, [(0, 0.15), (0.4, 0), (1, 0)])
            p.mouth = max(p.mouth, k * g); p.throat = max(p.throat, (0.25 + 0.6 * k) * g)
            p.lean += 6 * sin(beat * .pi / 2) * g
            p.lookY = mix(p.lookY, -1, g); p.lids = max(p.lids, 0.34 * g)
        case .steps:
            // Two steps to the left, two to the right.
            func side(_ n: Int) -> Double { [-3.0, -6, -3, 0, 3, 6, 3, 0][n % 8] }
            p.slide += mix(side(n), side(n + 1), seg(b, 0.35, 0.85, .easeInOut)) * g
            p.lift += 2.4 * bell(b, 0.35, 0.85) * g
            p.lean += 5 * (n % 8 < 2 || n % 8 == 7 ? -1.0 : 1.0) * g
        }
        // At the end of some of them it turns around.
        if n % 8 >= 6, seeded(n / 8 + tune, 9) > 0.5, g > 0.6 { p.spin = seg((beat - Double(n / 8 * 8) - 6) / 2, 0.05, 0.8, .easeInOut).truncatingRemainder(dividingBy: 1) }
    }

    private func bell(_ t: Double, _ a: Double, _ b: Double) -> Double { let k = clamp((t - a) / (b - a)); return 4 * k * (1 - k) }

    /// Points at something with its tongue: a record on the turntable.
    func snatch(side: Double) { aim = side; play(.snatch) }

    // MARK: Screen

    /// From frog pixels to screen points.
    func screen(_ p: CGPoint, _ pose: Pose) -> CGPoint { CGPoint(x: ground.x + (p.x + pose.slide.rounded()) * size, y: ground.y + (p.y - pose.lift) * size) }

    /// The middle of its mouth, on the screen.
    func mouth() -> CGPoint { let p = pose(); return screen(art.mouth(p), p) }

    /// Whether a click lands on the frog.
    func contains(_ point: CGPoint) -> Bool {
        let x = (point.x - ground.x) / size, y = (point.y - ground.y) / size, room = 10 * clamp(fat.value)
        return abs(x) < 10 + room && y < 1 && y > -15 - room
    }
}
