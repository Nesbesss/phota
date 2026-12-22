import AppKit

/// The first time: where you are, what's done, and what it's waiting for. What you see of it is in StageSetup.
final class Setup {
    enum Step: String, CaseIterable { case hello, brain, terms, key, talk, hands, along, end }

    let pond = Pond(), checks = Checks()
    /// Your voice needs a newer macOS.
    let steps: [Step] = { if #available(macOS 26, *) { Step.allCases } else { Step.allCases.filter { $0 != .talk } } }()
    var at = 0
    var step: Step { steps[at] }
    private(set) var done: Set<Step> = []
    /// The key you call it with. The app has the real one.
    var key = OneKey(), onKey: () -> Void = {}

    /// You asked for it in the menu, so it starts as soon as there's room.
    var isWanted = false
    /// On its way to the first pad, or to the next one. And when its paper unfolds.
    /// The name in the box is only a guess, until you type.
    var isGuess = false
    var isArriving = false, isHopping = false, opensAt: Double?
    /// What you tried here.
    var hasTapped = false, heard = "", tries = 0
    /// What macOS is asking you right now, or the terminal, or your browser.
    var asked: Checks.Need?

    // Outside of Phota's own window, the frog in every app does the talking.
    var isOutside: () -> Bool = { false }, guide: (String) -> Void = { _ in }, thank: () -> Void = {}, hush: () -> Void = {}
    private var watching: Task<Void, Never>?, isGuiding = false

    // MARK: What it remembers

    /// What to call you. You can leave it empty.
    static var name: String {
        get { Kept.store.string(forKey: "called") ?? "" }
        set { Kept.store.set(newValue, forKey: "called") }
    }
    /// The first name of your account, to begin with.
    static var guess: String {
        #if DEBUG
        if Checks.isPretending { return UserDefaults.standard.string(forKey: "me") ?? "Sam" }
        #endif
        return tidy(NSFullUserName().split(separator: " ").first.map(String.init) ?? "")
    }
    static func tidy(_ s: String) -> String { String(s.filter { $0.isLetter || $0.isNumber || " -'’.".contains($0) }.prefix(24)).trimmingCharacters(in: .whitespaces) }

    enum State: String { case going, done, later }
    var state: State? {
        get { Kept.store.string(forKey: "first time").flatMap(State.init) }
        set { Kept.store.set(newValue?.rawValue, forKey: "first time") }
    }
    /// Somebody new, or it was in the middle of it when it had to start again.
    var startsByItself: Bool {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "film") != nil { return UserDefaults.standard.bool(forKey: "setup") }
        #endif
        return state == .going || state == nil && !Saved.isThere
    }

    func begin() {
        let isBack = state == .going, old = Kept.store.stringArray(forKey: "first steps") ?? []
        done = isBack ? Set(old.compactMap(Step.init)) : []
        at = isBack ? Kept.store.string(forKey: "first step").flatMap(Step.init).flatMap(steps.firstIndex) ?? 0 : 0
        state = .going
        isWanted = false; hasTapped = false; heard = ""; tries = 0; asked = nil; opensAt = nil; isHopping = false
        keep()
        // So the answers are there before you get to them.
        Task { _ = await checks.look(for: Checks.Need.allCases) }
    }

    func keep() { Kept.store.set(step.rawValue, forKey: "first step"); Kept.store.set(done.map(\.rawValue), forKey: "first steps") }

    /// True if its flower wasn't open yet.
    func finish(_ s: Step) -> Bool {
        guard let i = steps.firstIndex(of: s), done.insert(s).inserted else { return false }
        keep()
        return pond.bloom(i)
    }

    /// The next pad. Without a brain there's nothing to say yes to.
    func next(hasYes: Bool) -> Int {
        let i = at + 1
        return i < steps.count - 1 && steps[i] == .terms && !checks.canThink && !hasYes ? i + 1 : min(i, steps.count - 1)
    }

    // MARK: Watching along

    var needs: [Checks.Need] { switch step { case .brain: [.claude, .login]; case .talk: [.ears]; case .hands: [.hands, .eyes]; case .along: [.along]; default: [] } }

    /// As long as this page is open it looks every moment whether something changed, because macOS never says so.
    func watch(_ changed: @escaping (Set<Checks.Need>) -> Void) {
        rest()
        let needs = needs
        guard !needs.isEmpty else { return }
        watching = Task { [weak self] in
            // Also while you're in System Settings, and Phota is out of sight.
            let busy = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "setting up")
            defer { ProcessInfo.processInfo.endActivity(busy) }
            while !Task.isCancelled {
                guard let self else { return }
                let old = checks.on, new = await checks.look(for: needs)
                guard !Task.isCancelled else { return }
                if checks.on != old { changed(new) }
                showTheWay(new)
                let isSlow = needs.contains(.login)
                try? await Task.sleep(for: .milliseconds(isSlow ? 2000 : 700))
            }
        }
    }

    func rest() { watching?.cancel(); watching = nil; if isGuiding { isGuiding = false; hush() } }

    private func showTheWay(_ new: Set<Checks.Need>) {
        guard isOutside() else { if isGuiding { isGuiding = false; hush() }; return }
        guard let asked else { return }
        if new.contains(asked) { self.asked = nil; isGuiding = false; return thank() }
        guard !isGuiding else { return }
        isGuiding = true
        let words = switch asked {
        case .claude: "get claude code. i'll notice"
        case .login: "sign in here. i'll notice"
        case .ears: "switch on phota, so i can hear you"
        case .eyes: "switch on phota, then click me"
        case .hands, .along: "switch on phota for me"
        }
        guide(words)
    }
}
