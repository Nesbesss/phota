import AVFoundation

/// Everything you hear. All sounds are made on the spot from a few simple tones, and they share one scale, so whatever
/// happens at the same time fits together.
final class Sounds {
    let synth = Synth()
    private lazy var speaker = Speaker(synth)
    private var isRunning = false, checked = -1.0, lastSound = 0.0, now = 0.0, ticked = 0.0, count = 0
    /// While making a film there's no speaker. The film writes the sound down itself.
    var isSilent = false

    var isOn = Kept.store.object(forKey: "sound") as? Bool ?? true {
        didSet {
            Kept.store.set(isOn, forKey: "sound")
            if isOn { found() } else { synth.setHum(0) }
        }
    }

    /// Finds the sound card in advance, so the first hop isn't late.
    func warmUp() { speaker.warmUp() }

    /// While music plays, everything else keeps its voice down.
    var isBehindMusic = false

    private func play(_ notes: [Note]) {
        guard isOn else { return }
        synth.play(isBehindMusic ? notes.map { var n = $0; n.volume *= 0.42; return n } : notes)
        wake()
    }

    /// The speaker is only on while there's something to hear, so it doesn't keep your Mac awake.
    private func wake() {
        lastSound = now
        guard !isSilent, !isRunning || now - checked > 0.5 else { return }
        isRunning = true
        checked = now
        speaker.start()
    }

    func step(_ dt: Double) {
        now += dt
        guard isRunning, now - lastSound > 4, synth.isQuiet else { return }
        isRunning = false
        speaker.pause()
    }

    // MARK: The scale

    /// Five tones to the octave: A, B, C sharp, E, F sharp. Any of them sound good together. 0 is the A in the middle.
    private func tone(_ n: Int) -> Float {
        let steps = [0, 2, 4, 7, 9], octave = Int((Double(n) / 5).rounded(.down))
        return 440 * pow(2, Float(octave) + Float(steps[n - octave * 5]) / 12)
    }

    private func chance(_ salt: Double) -> Float { count += 1; return Float(seeded(count, salt)) }

    // MARK: The frog

    func frog(_ move: Frog.Move) {
        switch move {
        case .strike:
            play([Note(from: 520, to: 1900, wait: 0.05, length: 0.07, volume: 0.095, fade: 0.8, duty: 0.25, tone: 5000),
                  Note(from: 1500, to: 420, wait: 0.16, length: 0.09, volume: 0.068, fade: 1, duty: 0.125, tone: 4000)])
        case .hold:
            play([Note(from: 82, to: 165, length: 1.02, attack: 0.3, volume: 0.10, fade: 0, duty: 0.25, stutter: 21, tone: 700, toneTo: 2200)])
        case .burst:
            play([Note(wave: .triangle, from: 260, to: 34, length: 0.6, volume: 0.36, fade: 1.3),
                  Note(wave: .noise, from: 16000, to: 3000, length: 0.9, volume: 0.26, fade: 2, tone: 7000, toneTo: 260, echo: 0.25)]
                 + (0..<34).map { n in
                     // And then they come raining down.
                     let k = Float(n) / 34, t = tone(12 - Int(k * 14) + Int(chance(3) * 4))
                     return Note(from: t, to: t, wait: 0.16 + 1.25 * pow(k, 0.8) + 0.03 * chance(1), length: 0.07, volume: 0.025 * (1 - 0.5 * k), pan: chance(2) * 1.6 - 0.8, duty: 0.25, tone: 3600, echo: 0.3)
                 })
        case .spit:
            play([Note(wave: .noise, from: 9000, to: 5000, wait: 0.07, length: 0.10, volume: 0.17, tone: 1500, toneTo: 500),
                  Note(wave: .triangle, from: 130, to: 420, wait: 0.07, length: 0.10, volume: 0.20)])
        case .no:
            play([Note(from: 208, to: 196, wait: 0.05, length: 0.14, volume: 0.07, fade: 0.7, duty: 0.25, tone: 1500), Note(from: 156, to: 139, wait: 0.24, length: 0.22, volume: 0.07, fade: 1, duty: 0.25, tone: 1300)])
        case .wake:
            // Eyes open: up the stairs, and the light goes on.
            play((0..<11).map { Note(from: tone($0 - 5), to: tone($0 - 5), wait: 0.028 * Float($0), length: 0.10, volume: 0.05, pan: Float($0) / 11 - 0.5, duty: 0.25, tone: 4200, echo: 0.3) }
                 + [0, 2, 3, 5, 7].map { Note(wave: .triangle, from: tone($0), to: tone($0), wait: 0.32, length: 1.7, attack: 0.01, volume: 0.10, fade: 1.8, echo: 0.4) }
                 + [Note(wave: .noise, from: 20000, to: 20000, wait: 0.05, length: 1.3, attack: 0.3, volume: 0.13, fade: 1.5, tone: 900, toneTo: 7000, isHollow: true)])
        case .snatch:
            play([Note(from: 320, to: 1500, wait: 0.09, length: 0.10, volume: 0.10, fade: 0.8, duty: 0.25, tone: 5000),
                  Note(from: 1300, to: 240, wait: 0.27, length: 0.24, volume: 0.075, fade: 0.8, duty: 0.125, tone: 3600)])
        case .blink, .croak, .hop, .gulp, .inhale, .trance, .listen: break
        }
    }

    /// Small hops are quieter than big ones. It leaves the ground a bit after it crouches.
    func hop(_ height: Double) {
        let k = Float(clamp(height / 130, 0.2, 1))
        play([Note(wave: .triangle, from: 170, to: 300 + 230 * k, wait: 0.14, length: 0.08 + 0.10 * k, volume: 0.07 + 0.105 * k, fade: 1.2),
              Note(from: 172, to: 304 + 230 * k, wait: 0.14, length: 0.07 + 0.08 * k, volume: 0.032 * k, fade: 1.4, duty: 0.25, tone: 2600)])
    }

    func inhale(_ seconds: Float) {
        let n = Int(seconds * 16)
        play([Note(wave: .noise, from: 9000, to: 14000, length: seconds, attack: seconds * 0.45, volume: 0.23, fade: 0.25, tone: 300, toneTo: 2600, isHollow: true)]
             + (0..<n).map { Note(from: tone($0 - 5), to: tone($0 - 4), wait: 0.05 + (seconds - 0.1) * Float($0) / Float(n), length: 0.05, volume: 0.010 + 0.0015 * Float($0), duty: 0.25, tone: 3000) })
    }

    /// Ribbit.
    func croak() {
        play([Note(from: 262, to: 330, length: 0.13, attack: 0.012, volume: 0.13, fade: 0.35, duty: 0.25, stutter: 44, tone: 1300, toneTo: 1900),
              Note(from: 330, to: 540, wait: 0.17, length: 0.17, attack: 0.012, volume: 0.15, fade: 0.5, duty: 0.25, stutter: 52, tone: 1500, toneTo: 2600)])
    }

    /// Higher with every photo it eats.
    func gulp(_ n: Int = 0) {
        let up = tone(min(9, n)) / 440
        play([Note(wave: .triangle, from: 230 * up, to: 95 * up, length: 0.06, volume: 0.22, fade: 0.4), Note(wave: .triangle, from: 95 * up, to: 350 * up, wait: 0.06, length: 0.09, volume: 0.24, fade: 1)])
    }

    func land() {
        play([Note(wave: .triangle, from: 150, to: 62, length: 0.09, volume: 0.24, fade: 1), Note(wave: .noise, from: 6000, to: 3000, length: 0.035, volume: 0.070, tone: 900)])
    }

    // MARK: The dream

    func fallAsleep() {
        play([0, -2, -3, -5, -8].enumerated().map { n, t in Note(wave: .triangle, from: tone(t + 5) * 1.01, to: tone(t + 5) * 0.985, wait: 0.30 * Float(n), length: 0.9, attack: 0.02, volume: 0.10 - 0.01 * Float(n), echo: 0.6) })
        if isOn { synth.setHum(1); wake() }
    }

    func wakeUp() { synth.setHum(0) }

    /// A photo sinks into its head.
    func sink() { play([Note(wave: .triangle, from: 392, to: 196, length: 0.09, volume: 0.07, fade: 1, echo: 0.2)]) }

    /// A word comes out.
    func word(_ n: Int) {
        let t = tone([5, 8, 7, 10, 6, 9, 12, 7][n % 8])
        play([Note(wave: .triangle, from: t, to: t, length: 1.1, volume: 0.085, fade: 2.4, pan: n % 2 == 0 ? -0.4 : 0.4, echo: 0.7), Note(from: t * 2, to: t * 2, length: 0.25, volume: 0.010, fade: 2, pan: n % 2 == 0 ? -0.4 : 0.4, duty: 0.25, echo: 0.7)])
    }

    // MARK: Photos

    /// You move over a photo. Every column of the wall has its own pitch, from left to right.
    func tick(_ x: Double, _ y: Double) {
        guard now - ticked > 0.035 else { return }
        ticked = now
        let t = tone(4 + Int(x * 10) - Int(y * 4))
        play([Note(from: t, to: t, length: 0.035, volume: 0.030, fade: 1.2, pan: Float(x) * 1.2 - 0.6, tone: 3000)])
    }

    /// Every colour has its own chord.
    func open(_ ink: Int) {
        let root = ink % 5 - 2
        play([0, 2, 3, 5].enumerated().map { n, t in Note(from: tone(root + t), to: tone(root + t), wait: 0.034 * Float(n), length: n == 3 ? 0.22 : 0.06, volume: 0.055, duty: 0.25, tone: 3600, echo: 0.2) }
             + [Note(wave: .noise, from: 12000, to: 12000, length: 0.34, attack: 0.1, volume: 0.09, tone: 500, toneTo: 3000, isHollow: true)])
    }

    func close(_ ink: Int) {
        let root = ink % 5 - 2
        play([5, 3, 0].enumerated().map { n, t in Note(from: tone(root + t), to: tone(root + t), wait: 0.034 * Float(n), length: n == 2 ? 0.14 : 0.05, volume: 0.045, duty: 0.25, tone: 2800, echo: 0.1) }
             + [Note(wave: .noise, from: 12000, to: 12000, length: 0.26, attack: 0.05, volume: 0.07, tone: 2600, toneTo: 400, isHollow: true)])
    }

    func turn(_ way: Int) {
        let a = tone(3), b = tone(3 + way)
        play([Note(from: a, to: a, length: 0.04, volume: 0.068, pan: Float(way) * -0.4, duty: 0.25, tone: 3000), Note(from: b, to: b, wait: 0.045, length: 0.08, volume: 0.075, pan: Float(way) * 0.4, duty: 0.25, tone: 3400)])
    }

    /// Photos flutter to another place, like a deck of cards.
    func shuffle(_ many: Int) {
        let n = max(3, min(18, many / 3))
        play((0..<n).map { Note(wave: .noise, from: 14000, to: 9000, wait: 0.42 * pow(Float($0) / Float(n), 1.3), length: 0.022, volume: 0.064 * (1 - 0.5 * Float($0) / Float(n)), pan: chance(4) - 0.5, tone: 2200 + 1800 * chance(5)) })
    }

    /// You pick the frog up, and it passes one moment of a video after the other.
    func pick() { play([Note(wave: .triangle, from: 330, to: 700, length: 0.07, volume: 0.13, fade: 1)]) }
    func pass(_ part: Double) { let t = tone(3 + Int(part * 12)); play([Note(from: t, to: t, length: 0.028, volume: 0.032, pan: Float(part) - 0.5, tone: 3000)]) }
    func play(_ isOn: Bool) { play([Note(from: isOn ? 440 : 660, to: isOn ? 660 : 440, length: 0.07, volume: 0.055, duty: 0.25, tone: 2800)]) }

    // MARK: Music

    /// The needle comes down: a thud, and then some crackle.
    func needle() {
        play([Note(wave: .triangle, from: 120, to: 50, length: 0.10, volume: 0.24, fade: 1), Note(wave: .noise, from: 5000, to: 3000, length: 0.05, volume: 0.06, tone: 700)]
             + (0..<9).map { _ in Note(wave: .noise, from: 16000, to: 9000, wait: 0.06 + 0.7 * chance(7), length: 0.006 + 0.01 * chance(8), volume: 0.05 + 0.05 * chance(9), pan: chance(1) - 0.5, tone: 2600 + 2600 * chance(2)) })
    }

    /// You spin the record by hand. Faster is higher, and back sounds different from forth.
    func scratch(_ speed: Double) {
        guard now - ticked > 0.05 else { return }
        ticked = now
        let k = Float(clamp(abs(speed) / 14)), up = speed > 0
        play([Note(wave: .noise, from: 5000 + 11000 * k, to: up ? 16000 : 4000, length: 0.075, attack: 0.012, volume: 0.10 + 0.12 * k, fade: 0.6, tone: up ? 700 : 2600, toneTo: up ? 3400 : 600, isHollow: true),
              Note(from: up ? 190 : 420, to: up ? 520 : 150, length: 0.06, volume: 0.03 + 0.03 * k, fade: 0.8, duty: 0.25, tone: 1800)])
    }

    /// Headphones on: a snap over each ear.
    func phones(_ isOn: Bool) { play([0, 1].map { Note(from: isOn ? 700 : 420, to: isOn ? 980 : 260, wait: 0.05 + 0.055 * Float($0), length: 0.03, volume: 0.05, pan: $0 == 0 ? -0.6 : 0.6, duty: 0.25, tone: 3200) }) }

    /// A button of the record player.
    func button() { play([Note(from: 240, to: 190, length: 0.025, volume: 0.09, tone: 1600), Note(wave: .noise, from: 12000, to: 9000, length: 0.012, volume: 0.05, tone: 2600)]) }
    func loudness(_ v: Double) { guard now - ticked > 0.04 else { return }; ticked = now; let t = tone(Int(v / 10)); play([Note(from: t, to: t, length: 0.03, volume: 0.02 + 0.03 * Float(v / 100), duty: 0.25, tone: 2800)]) }

    // MARK: The main menu

    /// You put something down, and everything goes back.
    func put() { play([Note(wave: .triangle, from: 210, to: 90, length: 0.08, volume: 0.20, fade: 1), Note(wave: .noise, from: 8000, to: 4000, length: 0.03, volume: 0.05, tone: 1200)]) }
    func reset() { play([7, 5, 4, 2, 0].enumerated().map { n, t in Note(from: tone(t), to: tone(t), wait: 0.045 * Float(n), length: 0.09, volume: 0.05, pan: 0.5 - 0.25 * Float(n), duty: 0.25, tone: 3200, echo: 0.25) }); shuffle(30) }

    /// The cards come out one by one, up the scale.
    func cards(_ many: Int) {
        play((0..<many).map { let t = tone($0 + 1); return Note(from: t, to: t, wait: 0.14 + 0.06 * Float($0), length: 0.16, volume: 0.045, pan: Float($0) / Float(max(1, many - 1)) - 0.5, duty: 0.25, tone: 3400, echo: 0.3) })
    }

    func select(_ n: Int) { let t = tone(n + 1); play([Note(from: t, to: t, length: 0.06, volume: 0.068, duty: 0.25, tone: 2800)]) }

    func choose(_ n: Int, _ many: Int) {
        play([0, 2, 5].enumerated().map { i, t in Note(from: tone(n + t), to: tone(n + t), wait: 0.05 * Float(i), length: 0.16, volume: 0.05, duty: 0.25, tone: 3600, echo: 0.25) })
        shuffle(many)
    }

    // MARK: Cards it made

    /// It lives on your home screen now.
    func keep() { play([Note(wave: .triangle, from: 300, to: 620, length: 0.08, volume: 0.14, fade: 1)] + [3, 5, 8].enumerated().map { n, t in Note(from: tone(t), to: tone(t), wait: 0.07 + 0.06 * Float(n), length: 0.13, volume: 0.05, duty: 0.25, tone: 3600, echo: 0.3) }) }
    /// A pencil makes a tick, or rubs it out.
    func check(_ isOn: Bool) { play([0, 1].map { Note(wave: .noise, from: isOn ? 14000 : 9000, to: isOn ? 12000 : 7000, wait: 0.05 * Float($0), length: 0.035, attack: 0.006, volume: 0.06, tone: isOn ? 3000 : 1600, isHollow: true) } + (isOn ? [Note(from: tone(5), to: tone(7), wait: 0.10, length: 0.07, volume: 0.05, duty: 0.25, tone: 3200, echo: 0.2)] : [])) }
    /// One more, or one less.
    func count(_ n: Int) { let t = tone(max(-5, min(14, n))); play([Note(from: t, to: t, length: 0.06, volume: 0.06, duty: 0.25, tone: 3000, echo: 0.15), Note(from: 240, to: 190, length: 0.02, volume: 0.06, tone: 1600)]) }
    /// It has something for you.
    func news() { play([(0, 0.0), (4, 0.09), (7, 0.18), (9, 0.36)].map { t, w in Note(from: tone(t), to: tone(t), wait: Float(w), length: 0.13, volume: 0.055, duty: 0.25, tone: 3600, echo: 0.35) }) }
    /// A card gets turned over.
    func turned(_ n: Int) { let t = tone(4 + n * 2); play([Note(wave: .noise, from: 9000, to: 15000, length: 0.11, attack: 0.03, volume: 0.09, fade: 0.8, tone: 900, toneTo: 3400, isHollow: true), Note(from: t, to: t, wait: 0.09, length: 0.12, volume: 0.05, duty: 0.25, tone: 3600, echo: 0.3)]) }
    /// Time's up.
    func ring() { play((0..<12).map { let t = tone([7, 9][$0 % 2]); return Note(from: t, to: t, wait: Float($0 % 4) * 0.075 + Float($0 / 4) * 0.62, length: 0.07, volume: 0.08, duty: 0.25, tone: 4200, echo: 0.3) }) }

    // MARK: Its hands

    /// The water comes up around the screen, or goes down again.
    func pond(_ isUp: Bool) {
        play([Note(wave: .noise, from: 9000, to: 14000, length: 0.6, attack: 0.18, volume: 0.13, fade: 0.9, tone: isUp ? 380 : 2000, toneTo: isUp ? 2200 : 320, isHollow: true)]
             + (isUp ? [0, 3, 5, 7] : [7, 5, 3]).enumerated().map { n, t in Note(wave: .triangle, from: tone(t) * 0.94, to: tone(t), wait: 0.07 * Float(n) + 0.05, length: 0.10, volume: 0.075, fade: 1, pan: Float(n) * 0.3 - 0.45, echo: 0.35) })
    }
    /// It lands on a lily pad.
    func splash() { play([Note(wave: .triangle, from: 240, to: 120, length: 0.10, volume: 0.15, fade: 1), Note(wave: .noise, from: 12000, to: 7000, wait: 0.01, length: 0.16, attack: 0.01, volume: 0.07, fade: 0.9, tone: 1500, toneTo: 500, isHollow: true)]) }
    /// A flower opens: a little higher every time.
    func bloom(_ n: Int) { play([0, 2, 4, 7].enumerated().map { i, t in Note(wave: .triangle, from: tone(n + t), to: tone(n + t) * 1.01, wait: 0.07 * Float(i), length: 0.20, volume: 0.085, fade: 1, pan: 0.24 * Float(i) - 0.36, echo: 0.4) }) }
    /// A drop: it pressed something.
    func tap() {
        guard now - ticked > 0.05 else { return }
        ticked = now
        let t = tone(6 + Int(chance(11) * 4))
        play([Note(wave: .triangle, from: t * 0.6, to: t * 1.5, length: 0.055, volume: 0.13, fade: 1), Note(wave: .noise, from: 14000, to: 8000, length: 0.03, volume: 0.05, tone: 2400)])
    }

    // MARK: Froggy agent

    /// It talks: a little sound for every few letters, up and down the scale.
    func talk(_ letter: Character) {
        guard now - ticked > 0.055 else { return }
        ticked = now
        let n = Int(letter.unicodeScalars.first?.value ?? 97), t = tone([0, 2, 1, 3, 2, 4, 1][n % 7] - 3)
        play([Note(from: t, to: t * (letter == "?" ? 1.3 : 0.94), length: 0.045, attack: 0.004, volume: 0.045, fade: 1, duty: 0.25, tone: 1500), Note(wave: .triangle, from: t / 2, to: t / 2, length: 0.04, volume: 0.05, fade: 1)])
    }
    /// A sheet of paper comes up, or goes away.
    func paper(_ isOn: Bool) { play([Note(wave: .noise, from: 15000, to: 11000, length: 0.13, attack: 0.03, volume: 0.10, fade: 0.8, tone: isOn ? 900 : 3000, toneTo: isOn ? 3600 : 700, isHollow: true), Note(from: isOn ? 330 : 440, to: isOn ? 494 : 294, wait: 0.03, length: 0.05, volume: 0.03, duty: 0.25, tone: 2600)]) }
    /// Your question goes to the frog.
    func ask() { play([1, 3].enumerated().map { n, t in Note(from: tone(t), to: tone(t), wait: 0.05 * Float(n), length: 0.08, volume: 0.05, duty: 0.25, tone: 3200, echo: 0.2) }) }
    /// May I? It sounds like a question.
    func may() { play([Note(from: tone(0), to: tone(0), length: 0.10, volume: 0.06, duty: 0.25, tone: 2800, echo: 0.2), Note(from: tone(2), to: tone(4), wait: 0.13, length: 0.16, volume: 0.07, duty: 0.25, tone: 3200, echo: 0.3)]) }
    func answer(_ yes: Bool) { play((yes ? [2, 4, 7] : [2, 0]).enumerated().map { n, t in Note(from: tone(t), to: tone(t), wait: 0.05 * Float(n), length: 0.09, volume: 0.055, duty: 0.25, tone: 3000, echo: 0.2) }) }
    /// It starts to listen, or it has heard enough: a little door that opens and closes.
    func listen(_ isOn: Bool) { play((isOn ? [4, 7] : [7, 4]).enumerated().map { n, t in Note(wave: .triangle, from: tone(t), to: tone(t), wait: 0.05 * Float(n), length: 0.06, volume: 0.10, fade: 1) }) }
    /// Your words, typed all at once.
    func typed() { play((0..<6).map { let t = 900 + 500 * chance(6); return Note(from: t, to: t * 0.8, wait: 0.032 * Float($0), length: 0.016, volume: 0.045, tone: 3000) } + [Note(from: tone(7), to: tone(7), wait: 0.22, length: 0.09, volume: 0.04, duty: 0.25, tone: 3200, echo: 0.25)]) }
    /// Click: one look at your screen.
    func look() { play([Note(wave: .noise, from: 12000, to: 12000, length: 0.02, volume: 0.12, tone: 2600), Note(wave: .noise, from: 9000, to: 6000, wait: 0.07, length: 0.04, volume: 0.10, tone: 1700)]) }
    func hammer() { play([Note(from: 1250, to: 900, length: 0.03, volume: 0.05, fade: 1.2, duty: 0.25, tone: 3600, echo: 0.2), Note(wave: .noise, from: 9000, to: 5000, length: 0.03, volume: 0.08, tone: 1500)]) }
    /// It did a trick.
    func tada() { play([(0, 0.0, 0.10), (0, 0.12, 0.05), (4, 0.19, 0.30), (7, 0.19, 0.30), (12, 0.21, 0.36)].map { t, w, l in Note(from: tone(t), to: tone(t), wait: Float(w), length: Float(l), volume: 0.05, duty: 0.25, tone: 3800, echo: 0.35) } + (0..<5).map { let t = tone(14 + $0 * 2); return Note(wave: .triangle, from: t, to: t * 1.02, wait: 0.36 + 0.055 * Float($0), length: 0.07, volume: 0.05, fade: 1, echo: 0.4) }) }

    /// A line in the notebook.
    func scribble() { play((0..<5).map { Note(wave: .noise, from: 14000, to: 12000, wait: 0.06 * Float($0) + 0.02 * chance(3), length: 0.03, attack: 0.008, volume: 0.05, tone: 2400 + 1600 * chance(5), isHollow: true) }) }

    // MARK: Words

    /// The games on the cards. Small sounds, because there are a lot of them.
    func game(_ b: Console.Beep) {
        switch b {
        case .hop: play([Note(from: 330, to: 520, length: 0.05, volume: 0.05, duty: 0.25, tone: 3000)])
        case .eat: play([Note(from: tone(5), to: tone(5), length: 0.04, volume: 0.05, duty: 0.25, tone: 3600), Note(from: tone(8), to: tone(8), wait: 0.04, length: 0.05, volume: 0.05, duty: 0.25, tone: 3600)])
        case .hit: play([Note(from: 260, to: 130, length: 0.10, volume: 0.08, tone: 1600), Note(wave: .noise, from: 7000, to: 3000, length: 0.06, volume: 0.07, tone: 1400)])
        case .win: found()
        case .lose: play([4, 2, 0].enumerated().map { n, t in Note(from: tone(t), to: tone(t) * 0.96, wait: 0.11 * Float(n), length: 0.13, volume: 0.06, duty: 0.25, tone: 2600, echo: 0.2) })
        case .tick: play([Note(from: 700, to: 660, length: 0.016, volume: 0.035, duty: 0.25, tone: 3000)])
        }
    }

    func type() { let t = 900 + 500 * chance(6); play([Note(from: t, to: t * 0.8, length: 0.016, volume: 0.045, tone: 3000), Note(wave: .noise, from: 15000, to: 15000, length: 0.012, volume: 0.06, tone: 3500)]) }
    func erase() { play([Note(from: 520, to: 330, length: 0.03, volume: 0.045, tone: 2000), Note(wave: .noise, from: 9000, to: 9000, length: 0.014, volume: 0.05, tone: 1800)]) }
    func found() { play([0, 3, 5].enumerated().map { n, t in Note(from: tone(t + 2), to: tone(t + 2), wait: 0.05 * Float(n), length: 0.12, volume: 0.045, duty: 0.25, tone: 3600, echo: 0.3) }) }
}

/// Plays what the synthesizer makes. The sound card can be slow to answer, so all of that happens on a thread of its own.
private nonisolated final class Speaker: @unchecked Sendable {
    private let synth: Synth, queue = DispatchQueue(label: "phota.sound", qos: .userInitiated)
    private var engine: AVAudioEngine?

    init(_ synth: Synth) { self.synth = synth }

    func warmUp() { queue.async { [self] in make().prepare() } }
    func start() { queue.async { [self] in let e = make(); if !e.isRunning { try? e.start() } } }
    func pause() { queue.async { [self] in engine?.pause() } }

    private func make() -> AVAudioEngine {
        if let engine { return engine }
        let new = AVAudioEngine(), format = AVAudioFormat(standardFormatWithSampleRate: Double(Synth.rate), channels: 2)!, synth = synth
        let node = AVAudioSourceNode(format: format) { _, _, count, list in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            guard buffers.count > 1, let left = buffers[0].mData?.assumingMemoryBound(to: Float.self), let right = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            synth.render(Int(count), left: left, right: right)
            return noErr
        }
        new.attach(node)
        new.connect(node, to: new.mainMixerNode, format: format)
        #if DEBUG
        if let volume = UserDefaults.standard.string(forKey: "volume").flatMap(Float.init) { new.mainMixerNode.outputVolume = volume }
        #endif
        // Headphones went in or out: the next sound sets it up again for those.
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: new, queue: nil) { [weak self] _ in
            guard let self else { return }
            queue.async { self.engine = nil }
        }
        engine = new
        return new
    }
}
