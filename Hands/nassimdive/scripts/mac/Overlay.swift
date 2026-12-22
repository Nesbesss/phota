import AppKit

/// What the person sees while the AI has control.
///
/// A black island grows out of the notch, or hangs from the top edge of a display
/// without one, so it covers the menu bar and not the app being used. It says in
/// plain words what is happening. The screen edge glows, each control lights up as
/// it is used, and the pointer leaves a short wake. Only the Stop button takes clicks.
enum Overlay {
    static let aqua = NSColor(srgbRed: 0.33, green: 0.94, blue: 0.91, alpha: 1)
    static let azure = NSColor(srgbRed: 0.13, green: 0.62, blue: 1, alpha: 1)
    static let deep = NSColor(srgbRed: 0.12, green: 0.25, blue: 0.98, alpha: 1)
    static let coral = NSColor(srgbRed: 1, green: 0.42, blue: 0.36, alpha: 1)

    private static var stages: [Stage] = []
    private static var stops: [CGRect] = []
    private static let lock = NSLock()
    static let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    static var recordable = ProcessInfo.processInfo.environment["NASSIMDIVE_SHOW_OVERLAY_IN_RECORDINGS"] == "1"

    static func panel(_ r: NSRect, clicks: Bool) -> NSPanel {
        let p = Panel(contentRect: r, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // This resets the level, so it comes first. Below the menu bar its text would show through.
        p.isFloatingPanel = true
        p.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + (clicks ? 2 : 1))
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.ignoresMouseEvents = !clicks
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.hidesOnDeactivate = false
        p.animationBehavior = .none
        if !recordable { p.sharingType = .none }
        return p
    }

    static func show() {
        let full = NSScreen.screens.first?.frame.height ?? 0
        for s in NSScreen.screens {
            let stage = Stage(s, full)
            stages.append(stage)
            stage.enter()
            lock.lock(); stops.append(stage.stopArea); lock.unlock()
        }
        let t = Timer(timeInterval: 0.25, repeats: true) { _ in tick() }
        RunLoop.main.add(t, forMode: .common)
    }

    /// Folds the island back into the notch, then calls back.
    static func hide(_ reason: String?, then done: @escaping () -> Void) {
        let byPerson = reason == "escape" || reason == "button"
        over = true
        for s in stages { s.leave(byPerson) }
        DispatchQueue.main.asyncAfter(deadline: .now() + (byPerson ? 0.75 : 0.26), execute: done)
    }

    static func isStop(_ p: CGPoint) -> Bool { lock.lock(); defer { lock.unlock() }; return stops.contains { $0.contains(p) } }
    static var bounds: [CGRect] { lock.lock(); defer { lock.unlock() }; return stops }

    // MARK: what is happening

    private static let began = CACurrentMediaTime()
    private static var over = false, pending: String?, shown = "", lastSaid = 0.0, queued = false, verb = ""

    /// Words for one action. Typed text never appears here.
    static func begin(_ op: String, _ a: Map) {
        let quiet = ["ui", "state", "settle", "windows", "until", "value", "pageText", "remember", "focus"]
        switch op {
        case "click": verb = a.num("count", 1) > 1 ? "Double-clicking" : a.str("button", "") == "right" ? "Right-clicking" : "Clicking"
        case "setValue", "text", "pasteText": verb = "Filling in"
        case "selectItem": verb = "Choosing in"
        case "activate": verb = "Pressing"
        case "scrollIntoView": verb = "Scrolling to"
        case "move": verb = "Hovering over"
        default: verb = ""
        }
        if quiet.contains(op) {
            // Reading happens between all other steps. It must not hide their words.
            DispatchQueue.main.async { if CACurrentMediaTime() - lastSaid > 0.6 { say("Reading the screen") } }
            return
        }
        if !verb.isEmpty { if !a.has("control") { say(verb == "Filling in" ? "Typing" : verb) }; return }
        switch op {
        case "key":
            let k = a.str("keys", "")
            // A lone character could be part of a password.
            say(k.count > 1 ? "Pressing " + pretty(k) : "Typing")
        case "scroll": say("Scrolling")
        case "drag": say("Dragging")
        case "launch": say("Opening " + a.str("app", "an app"))
        case "filePick": say("Choosing a file")
        case "shot", "see", "watch": say("Taking a look")
        case "ocr", "findVisual": say("Searching the screen")
        case "reflex": say("Tracking targets")
        case "wait": say("Waiting")
        case "place": say("Arranging windows")
        default: say("Working")
        }
    }

    static func pretty(_ keys: String) -> String {
        let marks = ["cmd": "⌘", "command": "⌘", "meta": "⌘", "ctrl": "⌃", "control": "⌃", "alt": "⌥", "option": "⌥", "opt": "⌥", "shift": "⇧", "enter": "Return", "return": "Return",
                     "backspace": "⌫", "delete": "⌦", "escape": "Esc", "esc": "Esc", "tab": "Tab", "space": "Space", "arrowup": "↑", "arrowdown": "↓", "arrowleft": "←", "arrowright": "→"]
        return keys.lowercased().split(separator: "+").map { marks[String($0)] ?? $0.uppercased() }.joined()
    }

    static func say(_ text: String) {
        DispatchQueue.main.async {
            pending = text; lastSaid = CACurrentMediaTime()
            guard !queued else { return }
            queued = true
            // Batches run a step every few milliseconds. Show the latest, at a readable pace.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) {
                queued = false
                guard let p = pending, !over else { return }
                pending = nil
                if p != shown { shown = p; for s in stages { s.status(p, thinking: false) } }
            }
        }
    }

    /// The control that the current action resolved to.
    static func target(_ r: CGRect?, _ name: String) {
        let v = verb
        let short = name.count > 48 ? name.prefix(47) + "…" : name[...]
        if !v.isEmpty { say(short.isEmpty ? v : v + " " + short) }
        guard let r, r.width > 1, r.height > 1, !v.isEmpty else { return }
        DispatchQueue.main.async { for s in stages where !over { s.flash(r) } }
    }
    static func moved(_ p: CGPoint) { DispatchQueue.main.async { for s in stages where !over { s.pointer(p) } } }
    static func clicked(_ p: CGPoint) { DispatchQueue.main.async { for s in stages where !over { s.ripple(p) } } }

    private static func tick() {
        guard !over else { return }
        let now = CACurrentMediaTime(), t = Int(now - began), clock = String(format: "%d:%02d", t / 60, t % 60)
        let thinking = now - lastSaid > 1.3 && !Session.busy
        for s in stages {
            s.time(clock)
            if thinking, shown != "Thinking" { s.status("Thinking", thinking: true); s.rest() }
        }
        if thinking { shown = "Thinking" }
    }

    // MARK: Esc

    /// Esc from a real keyboard ends the session. Our own Esc does not.
    private static var tap: CFMachPort?
    static func watchEscape() -> Bool {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask, callback: { _, type, e, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { if let t = Overlay.tap { CGEvent.tapEnable(tap: t, enable: true) } }
            else if type == .keyDown, e.getIntegerValueField(.keyboardEventKeycode) == 53, e.getIntegerValueField(.eventSourceUserData) != Session.marker { Session.stop("escape") }
            return Unmanaged.passUnretained(e)
        }, userInfo: nil) else { return false }
        tap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }
}

/// AppKit moves small windows out of the menu bar, which would leave Stop away from
/// the place the helper protects.
final class Panel: NSPanel {
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
}

/// The Stop button. It fills with colour under the pointer.
final class StopView: NSView {
    private let label = CATextLayer(), cap = CATextLayer(), square = CALayer()
    init(_ size: CGSize, _ scale: CGFloat) {
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        let l = layer!
        l.cornerRadius = size.height / 2; l.cornerCurve = .continuous
        square.frame = CGRect(x: 10, y: (size.height - 8) / 2, width: 8, height: 8); square.cornerRadius = 2
        label.frame = CGRect(x: 23, y: (size.height - 15) / 2, width: 32, height: 15)
        cap.frame = CGRect(x: size.width - 34, y: (size.height - 14) / 2, width: 26, height: 14)
        cap.cornerRadius = 4; cap.alignmentMode = .center
        for t in [label, cap] { t.contentsScale = scale }
        for x in [square, label, cap] { l.addSublayer(x) }
        paint(false)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel("Stop Nassimdive")
    }
    required init?(coder: NSCoder) { nil }
    private func paint(_ hot: Bool) {
        let ink = hot ? NSColor(white: 0.06, alpha: 1) : Overlay.coral
        layer!.backgroundColor = Overlay.coral.withAlphaComponent(hot ? 1 : 0.2).cgColor
        square.backgroundColor = ink.cgColor
        label.string = NSAttributedString(string: "Stop", attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: ink])
        cap.string = NSAttributedString(string: "esc", attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: ink.withAlphaComponent(0.9)])
        cap.backgroundColor = ink.withAlphaComponent(0.16).cgColor
    }
    override func mouseEntered(with event: NSEvent) { paint(true) }
    override func mouseExited(with event: NSEvent) { paint(false) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { Session.stop("button"); return true }
    override func mouseDown(with event: NSEvent) {
        if event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Session.marker { Session.stop("button") }
    }
}

/// Everything drawn on one display.
final class Stage {
    let stopArea: CGRect, sheet: NSPanel, button: NSPanel, root: CALayer
    private let origin: CGPoint, full: CGFloat, scale: CGFloat
    private let edge = CALayer(), body = CAShapeLayer(), words = CALayer(), mark = CAShapeLayer(), rim = CAShapeLayer()
    private let line = CATextLayer(), clock = CATextLayer(), halo = CALayer()
    private let open: CGRect, shut: CGRect
    private var at: CGPoint?, flashes = 0

    convenience init(_ s: NSScreen, _ full: CGFloat) {
        var housing: ClosedRange<CGFloat>?
        var bar = max(24, s.frame.maxY - s.visibleFrame.maxY)
        if s.safeAreaInsets.top > 0, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea, l.maxX < r.minX {
            housing = (l.maxX - s.frame.minX)...(r.minX - s.frame.minX)
            bar = s.safeAreaInsets.top
        }
        self.init(s.frame, bar: min(bar, 40), housing: housing, scale: s.backingScaleFactor, full: full)
    }

    init(_ frame: CGRect, bar: CGFloat, housing: ClosedRange<CGFloat>?, scale: CGFloat, full: CGFloat) {
        self.full = full; origin = frame.origin; self.scale = scale
        let size = frame.size
        sheet = Overlay.panel(frame, clicks: false)
        let v = NSView(frame: NSRect(origin: .zero, size: size)); v.wantsLayer = true
        sheet.contentView = v; root = v.layer!

        // The camera housing, or an empty gap in the middle of a plain display.
        let gap = CGRect(x: housing?.lowerBound ?? size.width / 2, y: 0, width: housing.map { $0.upperBound - $0.lowerBound } ?? 0, height: 0)
        let wing: CGFloat = 118, row: CGFloat = 27, height = bar + row
        open = CGRect(x: gap.minX - wing, y: size.height - height, width: gap.width + wing * 2, height: height)
        shut = gap.width > 0 ? CGRect(x: gap.minX, y: size.height - bar, width: gap.width, height: bar) : CGRect(x: open.midX - 60, y: size.height - 1, width: 120, height: 1)

        let hit = CGSize(width: 96, height: 22)
        let local = CGRect(x: open.maxX - 11 - hit.width, y: size.height - bar / 2 - hit.height / 2, width: hit.width, height: hit.height)
        let r = local.offsetBy(dx: origin.x, dy: origin.y)
        button = Overlay.panel(r, clicks: true)
        button.contentView = StopView(hit, scale)
        stopArea = CGRect(x: r.minX, y: full - r.maxY, width: r.width, height: r.height)

        glow(size, notched: gap.width > 0)
        island(size, bar: bar, row: row)
        pointerLayer()
    }

    // MARK: drawing

    private func glow(_ size: CGSize, notched: Bool) {
        // The soft edge is drawn once into a picture. Turning colours behind it is
        // then cheap, where a live blur would cost the GPU a full screen every frame.
        let w = Int(size.width), h = Int(size.height), top: CGFloat = notched ? 12 : 0
        if let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            let p = CGMutablePath(), W = size.width, H = size.height
            p.move(to: CGPoint(x: 0, y: 0)); p.addLine(to: CGPoint(x: 0, y: H - top))
            p.addQuadCurve(to: CGPoint(x: top, y: H), control: CGPoint(x: 0, y: H)); p.addLine(to: CGPoint(x: W - top, y: H))
            p.addQuadCurve(to: CGPoint(x: W, y: H - top), control: CGPoint(x: W, y: H)); p.addLine(to: CGPoint(x: W, y: 0)); p.closeSubpath()
            c.setStrokeColor(.white)
            for (blur, width, alpha) in [(CGFloat(46), CGFloat(5), CGFloat(0.55)), (18, 4, 0.8), (0, 3.5, 1)] {
                c.setAlpha(alpha); c.setLineWidth(width)
                c.setShadow(offset: .zero, blur: blur, color: blur > 0 ? .white : nil)
                c.addPath(p); c.strokePath()
            }
            let m = CALayer(); m.frame = CGRect(origin: .zero, size: size); m.contents = c.makeImage()
            edge.mask = m
        }
        edge.frame = CGRect(origin: .zero, size: size)
        let side = hypot(size.width, size.height), wheel = CAGradientLayer()
        wheel.type = .conic
        wheel.frame = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
        wheel.startPoint = CGPoint(x: 0.5, y: 0.5); wheel.endPoint = CGPoint(x: 0.5, y: 0)
        let a = Overlay.aqua, z = Overlay.azure, d = Overlay.deep
        wheel.colors = [a, z, d, d.withAlphaComponent(0.35), z, a, z, d, d.withAlphaComponent(0.35), z, a].map { $0.cgColor }
        edge.addSublayer(wheel)
        root.addSublayer(edge)
        if !Overlay.calm {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.byValue = -2 * CGFloat.pi; spin.duration = 14; spin.repeatCount = .infinity
            spin.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
            wheel.add(spin, forKey: "spin")
            let breathe = CABasicAnimation(keyPath: "opacity")
            breathe.fromValue = 0.72; breathe.toValue = 1; breathe.duration = 2.6; breathe.autoreverses = true; breathe.repeatCount = .infinity
            breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            breathe.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
            wheel.add(breathe, forKey: "breathe")
        }
    }

    /// Flares out where it meets the top edge, like the housing itself.
    private func outline(_ r: CGRect, ear: CGFloat, corner: CGFloat, closed: Bool = true) -> CGPath {
        let p = CGMutablePath(), c = min(corner, r.height / 2), e = min(ear, r.height / 2)
        p.move(to: CGPoint(x: r.minX - e, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - e), control: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + c))
        p.addCurve(to: CGPoint(x: r.minX + c, y: r.minY), control1: CGPoint(x: r.minX, y: r.minY + c * 0.4), control2: CGPoint(x: r.minX + c * 0.4, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - c, y: r.minY))
        p.addCurve(to: CGPoint(x: r.maxX, y: r.minY + c), control1: CGPoint(x: r.maxX - c * 0.4, y: r.minY), control2: CGPoint(x: r.maxX, y: r.minY + c * 0.4))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - e))
        p.addQuadCurve(to: CGPoint(x: r.maxX + e, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
        if closed { p.closeSubpath() }
        return p
    }

    private func text(_ t: CATextLayer, _ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ colour: NSColor, digits: Bool = false) {
        let font = digits ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
        t.string = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: colour])
    }

    private func island(_ size: CGSize, bar: CGFloat, row: CGFloat) {
        body.fillColor = NSColor.black.cgColor
        body.shadowColor = Overlay.deep.cgColor; body.shadowOpacity = 0.55; body.shadowRadius = 16; body.shadowOffset = CGSize(width: 0, height: -5)
        rim.fillColor = nil; rim.lineWidth = 1; rim.strokeColor = Overlay.aqua.withAlphaComponent(0.34).cgColor
        body.path = outline(open, ear: 7, corner: 15); rim.path = outline(open, ear: 7, corner: 15, closed: false)
        root.addSublayer(body); root.addSublayer(rim)

        words.frame = CGRect(origin: .zero, size: size)
        // An N whose middle stroke dives below the surface.
        let side: CGFloat = 15, m = CGMutablePath()
        m.move(to: CGPoint(x: 1.5, y: 1.5)); m.addLine(to: CGPoint(x: 1.5, y: side - 1.5))
        m.addCurve(to: CGPoint(x: side - 1.5, y: 1.5), control1: CGPoint(x: side * 0.62, y: side - 1.5), control2: CGPoint(x: side * 0.38, y: 1.5))
        m.addLine(to: CGPoint(x: side - 1.5, y: side - 1.5))
        mark.path = m; mark.fillColor = nil; mark.lineWidth = 2.6; mark.lineCap = .round; mark.lineJoin = .round
        mark.strokeColor = Overlay.aqua.cgColor
        mark.frame = CGRect(x: open.minX + 14, y: size.height - bar / 2 - side / 2, width: side, height: side)
        let name = CATextLayer()
        name.frame = CGRect(x: open.minX + 36, y: size.height - bar / 2 - 8.5, width: 80, height: 17)
        text(name, "Nassimdive", 12.5, .semibold, .white)
        line.frame = CGRect(x: open.minX + 14, y: size.height - bar - row + 7, width: open.width - 28 - 44, height: 16)
        line.truncationMode = .end
        clock.frame = CGRect(x: open.maxX - 14 - 44, y: line.frame.minY, width: 44, height: 16); clock.alignmentMode = .right
        text(line, "Taking control", 12, .medium, NSColor(white: 0.86, alpha: 1)); text(clock, "0:00", 11.5, .medium, NSColor(white: 0.62, alpha: 1), digits: true)
        // Text is redrawn after the change, when a crossfade would show both strings at once.
        for t in [name, line, clock] { t.contentsScale = scale; t.actions = ["contents": NSNull()] }
        for l in [mark, name, line, clock] as [CALayer] { words.addSublayer(l) }
        root.addSublayer(words)
    }

    private func pointerLayer() {
        halo.bounds = CGRect(x: 0, y: 0, width: 40, height: 40); halo.opacity = 0
        let g = CAGradientLayer(); g.type = .radial; g.frame = halo.bounds
        g.startPoint = CGPoint(x: 0.5, y: 0.5); g.endPoint = CGPoint(x: 1, y: 1)
        g.colors = [Overlay.aqua.withAlphaComponent(0.5).cgColor, Overlay.azure.withAlphaComponent(0.16).cgColor, Overlay.azure.withAlphaComponent(0).cgColor]
        g.locations = [0, 0.45, 1]; g.cornerRadius = 20; g.masksToBounds = true
        halo.addSublayer(g)
        root.addSublayer(halo)
    }

    // MARK: moving

    private func morph(_ a: CGRect, _ b: CGRect, _ make: () -> CABasicAnimation) {
        for (l, closed) in [(body, true), (rim, false)] {
            let from = outline(a, ear: 7, corner: 15, closed: closed), to = outline(b, ear: 7, corner: 15, closed: closed)
            let m = make(); m.keyPath = "path"; m.fromValue = from; m.toValue = to
            l.path = to
            if !Overlay.calm { l.add(m, forKey: "morph") }
        }
    }
    private func fade(_ l: CALayer, _ from: Float, _ to: Float, _ time: Double, after: Double = 0) {
        let f = CABasicAnimation(keyPath: "opacity")
        f.fromValue = from; f.toValue = to; f.duration = time; f.beginTime = CACurrentMediaTime() + after; f.fillMode = .backwards
        l.opacity = to; l.add(f, forKey: "fade")
    }

    func enter() {
        sheet.orderFrontRegardless(); button.orderFrontRegardless()
        morph(shut, open) { let s = CASpringAnimation(); s.stiffness = 340; s.damping = 27; s.duration = s.settlingDuration; return s }
        fade(edge, 0, 1, 0.45); fade(words, 0, 1, 0.2, after: 0.13); fade(rim, 0, 1, 0.3, after: 0.1)
        if let b = button.contentView?.layer { fade(b, 0, 1, 0.2, after: 0.16) }
    }

    func leave(_ byPerson: Bool) {
        let wait = byPerson ? 0.5 : 0
        if byPerson {
            text(line, "Stopped. You have control.", 12, .semibold, .white)
            mark.removeAllAnimations(); mark.strokeColor = Overlay.coral.cgColor; rim.strokeColor = Overlay.coral.withAlphaComponent(0.6).cgColor
        }
        button.ignoresMouseEvents = true
        button.contentView?.layer?.opacity = 0
        halo.opacity = 0
        fade(edge, 1, 0, 0.22)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [self] in
            fade(words, 1, 0, 0.1); fade(rim, 1, 0, 0.2)
            morph(open, shut) { let e = CABasicAnimation(); e.duration = 0.22; e.timingFunction = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.8, 0.4); return e }
            body.shadowOpacity = 0
        }
    }

    func status(_ s: String, thinking: Bool) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        text(line, s, 12, .medium, NSColor(white: thinking ? 0.62 : 0.93, alpha: 1))
        CATransaction.commit()
        if thinking, !Overlay.calm {
            let p = CABasicAnimation(keyPath: "opacity")
            p.fromValue = 1; p.toValue = 0.35; p.duration = 0.8; p.autoreverses = true; p.repeatCount = .infinity
            p.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            mark.add(p, forKey: "think")
        } else { mark.removeAnimation(forKey: "think") }
    }
    func time(_ s: String) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        text(clock, s, 11.5, .medium, NSColor(white: 0.62, alpha: 1), digits: true)
        CATransaction.commit()
    }
    func rest() { halo.opacity = 0 }

    private func here(_ p: CGPoint) -> CGPoint? {
        let q = CGPoint(x: p.x - origin.x, y: full - p.y - origin.y)
        return root.bounds.contains(q) ? q : nil
    }

    /// Lights up one control. A batch leaves a short cascade across the form.
    func flash(_ r: CGRect) {
        guard flashes < 24, let c = here(CGPoint(x: r.midX, y: r.midY)) else { return }
        let l = CALayer(), box = CGRect(x: 0, y: 0, width: r.width + 8, height: r.height + 8)
        l.bounds = box; l.position = c; l.cornerRadius = min(9, box.height / 2); l.cornerCurve = .continuous
        l.borderWidth = 2; l.borderColor = Overlay.aqua.cgColor; l.backgroundColor = Overlay.aqua.withAlphaComponent(0.1).cgColor
        l.shadowColor = Overlay.azure.cgColor; l.shadowOpacity = 0.9; l.shadowRadius = 9; l.shadowOffset = .zero
        l.opacity = 0
        let o = CAKeyframeAnimation(keyPath: "opacity"); o.values = [0, 1, 1, 0]; o.keyTimes = [0, 0.1, 0.45, 1]
        let z = CABasicAnimation(keyPath: "transform.scale"); z.fromValue = Overlay.calm ? 1 : 1 + 10 / max(box.width, 100); z.toValue = 1
        play(l, [o, z], 0.75)
    }

    func pointer(_ p: CGPoint) {
        guard let q = here(p) else { halo.opacity = 0; at = nil; return }
        if let from = at, hypot(from.x - q.x, from.y - q.y) > 24, !Overlay.calm {
            let w = CAShapeLayer(), path = CGMutablePath()
            path.move(to: from); path.addLine(to: q)
            w.path = path; w.fillColor = nil; w.strokeColor = Overlay.aqua.cgColor; w.lineWidth = 2.5; w.lineCap = .round; w.opacity = 0
            let s = CABasicAnimation(keyPath: "strokeStart"); s.fromValue = 0; s.toValue = 1; s.timingFunction = CAMediaTimingFunction(name: .easeOut)
            let o = CABasicAnimation(keyPath: "opacity"); o.fromValue = 0.75; o.toValue = 0
            play(w, [s, o], 0.34)
        }
        CATransaction.begin(); CATransaction.setAnimationDuration(at == nil ? 0 : 0.09)
        halo.position = q; halo.opacity = 1
        CATransaction.commit()
        at = q
    }

    func ripple(_ p: CGPoint) {
        guard let q = here(p) else { return }
        let l = CALayer(); l.bounds = CGRect(x: 0, y: 0, width: 44, height: 44); l.position = q; l.cornerRadius = 22
        l.borderWidth = 2.5; l.borderColor = Overlay.aqua.cgColor; l.opacity = 0
        let z = CABasicAnimation(keyPath: "transform.scale"); z.fromValue = 0.25; z.toValue = Overlay.calm ? 0.25 : 1; z.timingFunction = CAMediaTimingFunction(name: .easeOut)
        let o = CABasicAnimation(keyPath: "opacity"); o.fromValue = 1; o.toValue = 0
        play(l, [z, o], 0.42)
    }

    private func play(_ l: CALayer, _ list: [CAAnimation], _ time: Double) {
        flashes += 1
        // Below the island, so nothing ever covers Stop.
        root.insertSublayer(l, below: body)
        let g = CAAnimationGroup(); g.animations = list; g.duration = time
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in l.removeFromSuperlayer(); self?.flashes -= 1 }
        l.add(g, forKey: nil)
        CATransaction.commit()
    }
}
