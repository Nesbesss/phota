import AVFoundation
import Synchronization

/// One simple tone. A sound is a handful of these.
nonisolated struct Note: Sendable {
    enum Wave: Sendable { case pulse, triangle, noise }

    var wave = Wave.pulse
    /// Its pitch slides from here to there, in Hz. Noise gets rougher when this is lower.
    var from: Float = 440, to: Float = 440
    /// In seconds: how long to wait, how long it lasts, and how long it takes to come in.
    var wait: Float = 0, length: Float = 0.1, attack: Float = 0.002
    var volume: Float = 0.1
    /// How it dies out: 0 not until the end, 1 evenly, more is faster.
    var fade: Float = 1.6
    /// -1 is left, 1 is right.
    var pan: Float = 0
    /// How much of a pulse is up: half sounds hollow, less sounds thinner.
    var duty: Float = 0.5
    /// How often a second it stutters. 0 is never.
    var stutter: Float = 0
    /// Everything above this pitch is softened. It slides along too.
    var tone: Float = 6000, toneTo: Float = 0
    /// Only what's around the tone, like the wind.
    var isHollow = false
    /// How much of it goes into the echo.
    var echo: Float = 0
}

/// Turns notes into sound, the way an old game console did: pulses, triangles and noise. It runs on the thread of the sound
/// card, which can't wait for anyone, so in there nothing is allocated and no lock is waited for.
nonisolated final class Synth: @unchecked Sendable {
    static let rate: Float = 48_000

    private struct Voice {
        var note = Note(), isOn = false
        /// In samples.
        var wait = 0, age = 0, length = 1
        var phase: Float = 0, held: Float = 0, bits: UInt32 = 1, low: Float = 0, band: Float = 0
    }

    private struct Inbox { var notes: [Note] = []; var hum: Float = 0 }
    private let inbox = Mutex(Inbox())
    private let quiet = Atomic<Bool>(true)

    // Only touched while rendering.
    private let voices = UnsafeMutableBufferPointer<Voice>.allocate(capacity: 72)
    private static let echoLength = 32_768
    private let echo = UnsafeMutableBufferPointer<SIMD2<Float>>.allocate(capacity: Synth.echoLength)
    private var at = 0, echoed = SIMD2<Float>.zero, tail: Float = 0
    private var hum: Float = 0, humGoal: Float = 0, humPhase = SIMD4<Float>.zero, humTime: Float = 0, humLow = SIMD2<Float>.zero

    init() {
        voices.initialize(repeating: Voice())
        echo.initialize(repeating: .zero)
        inbox.withLock { $0.notes.reserveCapacity(256) }
    }

    func play(_ notes: [Note]) { quiet.store(false, ordering: .relaxed); inbox.withLock { $0.notes += notes } }
    /// The deep hum of the dream, from 0 to 1. It comes and goes slowly.
    func setHum(_ level: Float) { quiet.store(false, ordering: .relaxed); inbox.withLock { $0.hum = level } }
    /// Nothing sounds anymore.
    var isQuiet: Bool { quiet.load(ordering: .relaxed) }

    // MARK: Rendering

    func render(_ count: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        inbox.withLockIfAvailable { box in
            for note in box.notes { start(note) }
            box.notes.removeAll(keepingCapacity: true)
            humGoal = box.hum
        }
        for i in 0..<count { left[i] = 0; right[i] = 0; echo[(at &+ i) & (Synth.echoLength - 1)] = .zero }
        var loudest: Float = 0, isBusy = false
        for i in voices.indices where voices[i].isOn { isBusy = true; sound(&voices[i], count, left, right) }
        for i in 0..<count {
            var out = SIMD2(left[i], right[i])
            if hum > 0.0005 || humGoal > 0 { out += drone() }
            // The echo crosses from one ear to the other, a bit duller every time.
            let back = echo[(at &- 9_600) & (Synth.echoLength - 1)], other = echo[(at &- 13_100) & (Synth.echoLength - 1)]
            let heard = SIMD2(back.x, other.y)
            echoed += (heard - echoed) * 0.3
            echo[at & (Synth.echoLength - 1)] += SIMD2(echoed.y, echoed.x) * 0.5
            out += heard * 0.8
            at &+= 1
            tail = max(tail * 0.9997, abs(heard.x) + abs(heard.y))
            // Never harsh, however much happens at once.
            out = out * 0.62 / (1 + SIMD2(abs(out.x), abs(out.y)) * 0.5)
            left[i] = out.x; right[i] = out.y
            loudest = max(loudest, abs(out.x), abs(out.y))
        }
        if !isBusy, humGoal == 0, hum < 0.001, tail < 0.0002, loudest < 0.0002, inbox.withLockIfAvailable({ $0.notes.isEmpty }) ?? false { quiet.store(true, ordering: .relaxed) }
    }

    private func start(_ note: Note) {
        // When everything is taken, the oldest makes room.
        var pick = 0, oldest = -1
        for i in voices.indices {
            if !voices[i].isOn { pick = i; break }
            if voices[i].wait == 0, voices[i].age > oldest { oldest = voices[i].age; pick = i }
        }
        var v = Voice()
        v.note = note; v.isOn = true
        v.wait = Int(note.wait * Synth.rate); v.length = max(1, Int(note.length * Synth.rate))
        v.bits = UInt32(truncatingIfNeeded: at) | 1
        voices[pick] = v
    }

    private func sound(_ v: inout Voice, _ count: Int, _ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>) {
        let n = v.note, skip = min(v.wait, count)
        v.wait -= skip
        guard skip < count else { return }
        let gainLeft = (1 - max(0, n.pan)) * n.volume, gainRight = (1 + min(0, n.pan)) * n.volume
        let slide = pow(n.to / n.from, 1 / Float(v.length)), toneTo = n.toneTo > 0 ? n.toneTo : n.tone
        var pitch = n.from * pow(slide, Float(v.age)), step: Float = 0, filter: Float = 0
        for i in skip..<count {
            guard v.age < v.length else { v.isOn = false; return }
            let k = Float(v.age) / Float(v.length)
            if v.age & 31 == 0 || i == skip { filter = 2 * sin(.pi * min(0.17, n.tone * pow(toneTo / n.tone, k) / Synth.rate)) }
            step = pitch / Synth.rate
            var x: Float
            switch n.wave {
            case .pulse: x = (v.phase < n.duty ? 1 : -1) + Synth.edge(v.phase, step) - Synth.edge((v.phase + 1 - n.duty).truncatingRemainder(dividingBy: 1), step)
            // Sixteen steps up and sixteen down.
            case .triangle: x = ((abs(v.phase * 4 - 2) - 1) * 7.5).rounded(.down) / 7.5 + 0.066
            case .noise: x = v.held
            }
            v.phase += step
            if v.phase >= 1 {
                v.phase -= v.phase.rounded(.down)
                v.bits = (v.bits >> 1) | ((v.bits ^ (v.bits >> 1)) & 1) << 14
                v.held = v.bits & 1 == 0 ? 1 : -1
            }
            pitch *= slide
            // Two filters in a row: one keeps what's below the tone, the other what's around it.
            v.low += filter * v.band
            v.band += filter * (x - v.low - 1.1 * v.band)
            x = n.isHollow ? v.band : v.low
            var loud = min(1, Float(v.age) / max(1, n.attack * Synth.rate)) * min(1, Float(v.length - v.age) / 200)
            if n.fade > 0 { loud *= pow(1 - k, n.fade) }
            if n.stutter > 0 { let t = (Float(v.age) / Synth.rate * n.stutter).truncatingRemainder(dividingBy: 1); loud *= t < 0.55 ? 1 : 0.12 }
            x *= loud
            left[i] += x * gainLeft
            right[i] += x * gainRight
            if n.echo > 0 { echo[(at &+ i) & (Synth.echoLength - 1)] += SIMD2(x * gainLeft, x * gainRight) * n.echo }
            v.age += 1
        }
    }

    /// Rounds off the corner of a pulse, so high notes don't squeak.
    @inline(__always) private static func edge(_ phase: Float, _ step: Float) -> Float {
        if phase < step { let t = phase / step; return t + t - t * t - 1 }
        if phase > 1 - step { let t = (phase - 1) / step; return t * t + t + t + 1 }
        return 0
    }

    /// Four slow tones that lean on each other, breathing in and out.
    private func drone() -> SIMD2<Float> {
        hum += (humGoal - hum) * 0.00002
        humTime += 1 / Synth.rate
        humPhase += SIMD4(110, 164.8, 220.6, 277.2) / Synth.rate
        for i in 0..<4 where humPhase[i] >= 1 { humPhase[i] -= 1 }
        var out = SIMD2<Float>.zero
        for i in 0..<4 {
            let wave = abs(humPhase[i] * 4 - 2) - 1, breath = 0.55 + 0.45 * sin(humTime * (0.9 + 0.37 * Float(i)) + Float(i) * 1.7), side: Float = i & 1 == 0 ? 0.75 : 0.35
            out += SIMD2(side, 1.1 - side) * wave * breath * (i == 0 ? 0.11 : 0.055)
        }
        humLow += (out - humLow) * 0.09
        return humLow * hum
    }
}
