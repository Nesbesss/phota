import AppKit

/// You work, and the frog sleeps next to you. When it wakes up, it's time for a break.
final class Focus {
    enum Phase: Equatable { case off, work, done, rest, ready }
    private(set) var phase = Phase.off, until = Date.distantPast, minutes = 25
    private var timer: Timer?, pulse: Timer?, awake: (any NSObjectProtocol)?
    /// Another phase begins. And every few seconds, so whoever draws it can see where you are.
    var onPhase: (Phase) -> Void = { _ in }, onPulse: () -> Void = {}

    var isOn: Bool { phase != .off }
    /// Shh. Nothing pops up now.
    var isNapping: Bool { phase == .work }

    #if DEBUG
    /// A minute can be shorter in a test.
    private static let minute = UserDefaults.standard.object(forKey: "minute") == nil ? 60 : UserDefaults.standard.double(forKey: "minute")
    #else
    private static let minute = 60.0
    #endif

    func start(_ minutes: Int) { self.minutes = minutes; go(.work, minutes) }
    /// Five minutes, or ten after a long time.
    var breakTime: Int { minutes >= 50 ? 10 : 5 }
    func rest() { go(.rest, breakTime) }
    func again() { start(minutes) }
    func stop() { go(.off, 0) }

    private func go(_ next: Phase, _ minutes: Int) {
        timer?.invalidate(); timer = nil
        if let awake { ProcessInfo.processInfo.endActivity(awake); self.awake = nil }
        phase = next
        until = .now + Double(minutes) * Focus.minute
        if next == .work || next == .rest {
            // Without this, macOS lets an app that's in the background doze off.
            awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "a timer is running")
            let t = Timer(fire: until, interval: 0, repeats: false) { [weak self] _ in MainActor.assumeIsolated { guard let self else { return }; if self.phase == .work { Growth.did(.focused) }; self.go(self.phase == .work ? .done : .ready, 0) } }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        if next == .off { pulse?.invalidate(); pulse = nil } else if pulse == nil { pulse = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.onPulse() } } }
        onPhase(next)
    }

    /// What it says on its label.
    var line: String? {
        let left = max(1, Int((until.timeIntervalSinceNow / Focus.minute).rounded(.up)))
        return switch phase {
        case .off: nil
        case .work: left == 1 ? "one minute" : "\(left) minutes"
        case .rest: "break, \(left == 1 ? "one minute" : "\(left) minutes")"
        case .done: "well done! click for a break"
        case .ready: "another \(minutes) minutes? click"
        }
    }
}

extension Host {
    var focus: Focus { froggy.focus }

    func startFocus(_ minutes: Int) {
        if isTalking { leaveTalk() }
        focus.start(minutes)
        sounds.fallAsleep()
        mention("good night. i'll wake you at \(Agenda.time(focus.until))", for: 4)
        say("Focus, \(Command.time(minutes))")
    }

    func endFocus() {
        focus.stop()
        sounds.wakeUp(); frog.play(.wake)
        mention("okay, i'm up", for: 3)
    }

    /// You clicked the frog while it naps, or when it's time for something else.
    func pokeFocus() {
        switch focus.phase {
        case .done: focus.rest(); sounds.answer(true); mention("go stretch your legs", for: 4)
        case .ready: focus.again(); sounds.fallAsleep(); mention("good night again", for: 3)
        case .work, .rest:
            enterTalk()
            paper.open(.talk, from: paperSpot); paper.begin(focus.phase == .work ? "are you asleep?" : "the break"); paper.busy = nil
            paper.say(focus.phase == .work ? "almost. \(focus.line ?? "") to go. shall we go on?" : "\(focus.line ?? ""). enjoy it.")
            paper.foot = .init(buttons: [.init(id: "nap-on", title: "go on", isMain: true), .init(id: "nap-off", title: "i'm done")])
        case .off: break
        }
    }

    func press(focus id: String) -> Bool {
        switch id {
        case "nap-on": sounds.button(); leaveTalk()
        case "nap-off": leaveTalk(); endFocus()
        default: return false
        }
        return true
    }
}
