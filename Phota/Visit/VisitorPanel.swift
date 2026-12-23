import AppKit
import Metal
import QuartzCore

/// A window as big as your screen that you never notice: you see through it, and you click through it, except where the
/// frog is. The app you were in stays in front, also while you type to the frog.
final class VisitorPanel: NSPanel {
    var takesKeys = false
    override var canBecomeKey: Bool { takesKeys }
    override var canBecomeMain: Bool { false }

    init(view: NSView) {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        title = "Froggy"
        contentView = view
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        // Above the Dock, and on every desktop, also next to an app that fills the screen.
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false; isReleasedWhenClosed = false; animationBehavior = .none
        isMovable = false; ignoresMouseEvents = true; acceptsMouseMovedEvents = true
    }

    /// Shortcuts are for the app below, and ⌘Q would be a nasty surprise. Copying and pasting is for the frog.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command), let view = contentView as? VisitorView else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers {
        case "v": view.paste(nil)
        case "c": view.copy(nil)
        case "w", ".": _ = view.visitor.key(53, "")
        default: break
        }
        return true
    }
}

final class VisitorView: PixelView, NSDraggingSource, NSWindowDelegate {
    let visitor: Visitor
    private let metal = CAMetalLayer()
    private var link: CADisplayLink?, last = 0.0, isFast = true, isSlow = false, isSwitching = false, pressed: CGPoint?, isHolding = false, watcher: Any?
    private var panel: VisitorPanel? { window as? VisitorPanel }

    init(visitor: Visitor) {
        self.visitor = visitor
        super.init(frame: .zero)
        metal.device = visitor.renderer.device
        metal.pixelFormat = .bgra8Unorm
        metal.colorspace = Color.space
        metal.framebufferOnly = true
        metal.isOpaque = false
        metal.backgroundColor = .clear
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
        registerForDraggedTypes([.fileURL])
        visitor.say = { [unowned self] in announce($0) }
        visitor.onShow = { [unowned self] in show(takesKeys: $0) }
        visitor.onHide = { [unowned self] in hide() }
        visitor.onKeys = { [unowned self] in keys($0) }
        visitor.here = { [unowned self] in here($0) }
        visitor.onShare = { [unowned self] file, r in NSSharingServicePicker(items: [file]).show(relativeTo: r, of: self, preferredEdge: .minY) }
        visitor.there = { [unowned self] in there($0) }
        visitor.screen = { [unowned self] in (window?.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) ?? CGMainDisplayID() }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer { metal }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var name: String { "Froggy" }
    override var things: [Described] { visitor.things }

    // MARK: Showing up

    /// On the screen where your pointer is.
    private var screen: NSScreen? {
        #if DEBUG
        // A test on another screen never shows up on yours.
        if let n = UserDefaults.standard.string(forKey: "screen").flatMap(Int.init) { return NSScreen.screens.indices.contains(n) ? NSScreen.screens[n] : nil }
        #endif
        return NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? .main
    }

    private func show(takesKeys: Bool) {
        guard let panel, let screen else { return }
        move(to: screen)
        panel.ignoresMouseEvents = true
        panel.takesKeys = takesKeys
        if takesKeys { panel.makeKeyAndOrderFront(nil); panel.makeFirstResponder(self) } else { panel.orderFrontRegardless() }
        if link == nil { link = displayLink(target: self, selector: #selector(tick)); link?.add(to: .main, forMode: .common) }
        link?.isPaused = false
        last = 0
        // Another app is another window. macOS tells the frog about clicks there, but not what you click on.
        if watcher == nil { watcher = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in MainActor.assumeIsolated { self?.elsewhere() } } }
    }

    private func move(to screen: NSScreen) {
        let f = screen.frame
        panel?.setFrame(f, display: false)
        metal.contentsScale = screen.backingScaleFactor
        metal.drawableSize = CGSize(width: f.width * screen.backingScaleFactor, height: f.height * screen.backingScaleFactor)
        visitor.resize(f.size, scale: screen.backingScaleFactor, floor: VisitorView.isFull(f) ? f.height : f.maxY - screen.visibleFrame.minY, roof: max(screen.safeAreaInsets.top, f.maxY - screen.visibleFrame.maxY))
    }

    /// The app you're in fills the whole screen. Then there's no Dock to sit on.
    private static func isFull(_ screen: CGRect) -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication, let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        return all.contains { w in
            guard w[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier, w[kCGWindowLayer as String] as? Int == 0, let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b) else { return false }
            return r.width >= screen.width && r.height >= screen.height
        }
    }

    // MARK: Its hands

    /// The Mac counts from the top left of its first screen. If the frog has something to do on another screen, it goes there.
    private func here(_ r: CGRect) -> CGRect {
        guard let window, let high = NSScreen.screens.first?.frame.height else { return r }
        let p = CGPoint(x: r.midX, y: high - r.midY)
        if !window.frame.contains(p), let other = NSScreen.screens.first(where: { $0.frame.contains(p) }), other.frame != window.frame { move(to: other) }
        return r.offsetBy(dx: -window.frame.minX, dy: window.frame.maxY - high)
    }
    private func there(_ r: CGRect) -> CGRect {
        guard let window, let high = NSScreen.screens.first?.frame.height else { return r }
        return r.offsetBy(dx: window.frame.minX, dy: high - window.frame.maxY)
    }

    /// While the frog works, this window lets every click through. The stop button is a tiny window of its own, so a click
    /// of the frog can never end up in the wrong place.
    private lazy var button: NSPanel = {
        let b = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        b.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        b.isOpaque = false; b.hasShadow = false; b.backgroundColor = NSColor(white: 1, alpha: 0.004)
        b.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        b.hidesOnDeactivate = false; b.isReleasedWhenClosed = false; b.animationBehavior = .none
        let v = StopView(); v.onPress = { [unowned self] in visitor.pressStop() }; v.onHot = { [unowned self] in visitor.label.isHot = $0; visitor.redraw() }
        b.contentView = v
        return b
    }()
    private func placeButton() {
        guard let f = visitor.stopFrame, let window else { if button.isVisible { button.orderOut(nil); visitor.label.isHot = false }; return }
        let r = CGRect(x: window.frame.minX + f.minX - 4, y: window.frame.maxY - f.maxY - 4, width: f.width + 8, height: f.height + 8)
        if button.frame != r { button.setFrame(r, display: false) }
        if !button.isVisible { button.orderFrontRegardless() }
    }

    private func hide() {
        button.orderOut(nil)
        link?.isPaused = true
        if let watcher { NSEvent.removeMonitor(watcher) }
        watcher = nil
        panel?.takesKeys = false
        panel?.orderOut(nil)
        // As long as nobody sees it, it doesn't need any memory.
        metal.drawableSize = CGSize(width: 8, height: 8)
    }

    /// Whether you're typing to the frog, or to the app below it.
    private func keys(_ isMine: Bool) {
        guard let panel, panel.isVisible else { return }
        isSwitching = true
        defer { isSwitching = false }
        panel.takesKeys = isMine
        if isMine { panel.makeKeyAndOrderFront(nil); panel.makeFirstResponder(self) } else if panel.isKeyWindow { panel.orderOut(nil); panel.orderFrontRegardless() }
    }

    func windowDidResignKey(_ notification: Notification) { if !isSwitching { visitor.lostKeys() } }
    private func elsewhere() { if !isSwitching { visitor.lostKeys() } }

    // MARK: The screen

    @objc private func tick(_ link: CADisplayLink) {
        let dt = last == 0 ? 1 / 120 : min(1 / 20, link.targetTimestamp - last)
        last = link.targetTimestamp
        guard dt > 0, let window else { return }
        let m = NSEvent.mouseLocation, p = CGPoint(x: m.x - window.frame.minX, y: window.frame.maxY - m.y)
        if !isHolding { visitor.move(to: window.frame.contains(m) ? p : nil) }
        let isThrough = !visitor.covers(p)
        if window.ignoresMouseEvents != isThrough { window.ignoresMouseEvents = isThrough; if window.isKeyWindow { (isThrough ? NSCursor.arrow : .pointingHand).set() } }
        let isNew = visitor.step(dt)
        placeButton()
        guard visitor.mood != .away else { return }
        // Asleep it hardly moves, so your battery can sleep too.
        let slow = visitor.mood == .nap && !visitor.isLively
        if visitor.isLively != isFast || slow != isSlow {
            isFast = visitor.isLively; isSlow = slow
            link.preferredFrameRateRange = isSlow ? CAFrameRateRange(minimum: 6, maximum: 12, preferred: 10) : isFast ? CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120) : CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
        }
        guard isNew else { return }
        guard let drawable = metal.nextDrawable() else { return visitor.redraw() }
        visitor.draw(into: drawable.texture) { $0.present(drawable) }
    }

    // MARK: The mouse

    private func place(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    override func mouseDown(with event: NSEvent) {
        let p = place(event)
        // You want to talk to it, so your keys are for the frog. Not while it's working: then a click only opens its paper.
        if visitor.mood == .here || visitor.mood == .talk { keys(true) }
        isHolding = visitor.press(at: p)
        pressed = isHolding ? nil : p
    }

    override func mouseDragged(with event: NSEvent) {
        let p = place(event)
        if isHolding { NSCursor.closedHand.set(); return visitor.drag(to: p) }
        guard let from = pressed, hypot(p.x - from.x, p.y - from.y) > 5, let path = visitor.file(at: from) else { return }
        pressed = nil
        let drag = NSDraggingItem(pasteboardWriter: NSURL(fileURLWithPath: path))
        drag.setDraggingFrame(CGRect(x: p.x - 32, y: p.y - 32, width: 64, height: 64), contents: NSWorkspace.shared.icon(forFile: path))
        beginDraggingSession(with: [drag], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        if isHolding { visitor.release(at: place(event)) } else if pressed != nil { visitor.click(at: place(event)) }
        isHolding = false; pressed = nil
    }

    override func scrollWheel(with event: NSEvent) { visitor.scroll(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 14)) }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { sender.draggingSource as AnyObject? === self ? [] : .copy }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool { eat(sender.draggingPasteboard) }

    private func eat(_ board: NSPasteboard) -> Bool {
        let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return false }
        keys(true)
        visitor.feed(urls.map(\.path))
        return true
    }

    // MARK: The keyboard

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { return }
        _ = visitor.key(event.keyCode, event.characters ?? "", again: event.isARepeat)
    }
    override func keyUp(with event: NSEvent) { Console.now?.up(event.keyCode, event.characters ?? "") }

    @objc func paste(_ sender: Any?) {
        if eat(.general) { return }
        if let text = NSPasteboard.general.string(forType: .string)?.split(whereSeparator: \.isNewline).joined(separator: " "), !text.isEmpty { visitor.paste(String(text.prefix(4000))) }
    }

    @objc func copy(_ sender: Any?) {
        guard let words = visitor.copyAnswer() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(words, forType: .string)
    }
}

/// The part of the stop button you can press. The frog draws it.
private final class StopView: NSView {
    var onPress: () -> Void = {}, onHot: (Bool) -> Void = { _ in }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onPress() }
    override func mouseEntered(with event: NSEvent) { onHot(true); NSCursor.pointingHand.set() }
    override func mouseExited(with event: NSEvent) { onHot(false); NSCursor.arrow.set() }
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { "Stop the frog" }
    override func accessibilityPerformPress() -> Bool { onPress(); return true }
}
