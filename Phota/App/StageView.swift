import AppKit
import Metal
import QuartzCore

/// The one view. It passes on what you do, and asks the stage for a new picture whenever the screen is ready for one.
final class StageView: PixelView, NSDraggingSource, NSMenuItemValidation {
    let stage: Stage
    private let metal = CAMetalLayer()
    private var link: CADisplayLink?
    private var last = 0.0, touched = 0.0, isFast = true
    private var pressed: CGPoint?, isHolding = false
    override var things: [Described] { stage.things }
    /// The show only runs once it's true, and only while you can see it.
    var isRunning = false
    var isVisible = true { didSet { link?.isPaused = !isVisible } }

    init(stage: Stage, device: MTLDevice) {
        self.stage = stage
        super.init(frame: .zero)
        metal.device = device
        metal.pixelFormat = .bgra8Unorm
        metal.colorspace = Color.space
        metal.framebufferOnly = true
        metal.isOpaque = true
        metal.backgroundColor = .black
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
        stage.say = { [unowned self] in announce($0) }
        stage.onShare = { [unowned self] file, r in NSSharingServicePicker(items: [file]).show(relativeTo: r, of: self, preferredEdge: .minY) }
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func makeBackingLayer() -> CALayer { metal }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: The screen

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        guard let window else { return }
        window.makeFirstResponder(self)
        fit()
        link = displayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
        isFast = false
        touch()
    }

    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); fit() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); fit() }

    private func fit() {
        guard let window, bounds.width > 1 else { return }
        let scale = window.backingScaleFactor
        metal.contentsScale = scale
        metal.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        stage.resize(bounds.size, scale: scale)
    }

    @objc private func tick(_ link: CADisplayLink) {
        let dt = last == 0 ? 1 / 120 : min(1 / 20, link.targetTimestamp - last)
        last = link.targetTimestamp
        guard isRunning, dt > 0 else { return }
        let isNew = stage.step(dt)
        pace()
        guard isNew else { return }
        guard let drawable = metal.nextDrawable() else { return stage.redraw() }
        stage.draw(into: drawable.texture) { $0.present(drawable) }
    }

    /// As fast as the screen goes while things move. When it's only the frog, 30 times a second is plenty.
    private func pace() {
        let fast = stage.isLively || CACurrentMediaTime() - touched < 0.5
        guard fast != isFast else { return }
        isFast = fast
        link?.preferredFrameRateRange = fast ? CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120) : CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
    }

    /// You did something, so don't wait for the next slow frame.
    private func touch() { touched = CACurrentMediaTime(); pace() }

    // MARK: The mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    private func place(_ event: NSEvent) -> CGPoint { touch(); return convert(event.locationInWindow, from: nil) }

    override func mouseMoved(with event: NSEvent) {
        letGo()
        stage.move(to: place(event))
        (stage.isOverSomething ? NSCursor.pointingHand : .arrow).set()
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) { stage.move(to: nil) }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = place(event)
        isHolding = stage.press(at: p)
        pressed = isHolding ? nil : p
    }

    /// If macOS never said you let go, for example because another window came up, you did anyway.
    private func letGo() { if isHolding, NSEvent.pressedMouseButtons & 1 == 0 { isHolding = false; stage.release() } }

    override func mouseUp(with event: NSEvent) {
        if isHolding { stage.release() } else if pressed != nil { stage.click(at: place(event)) }
        pressed = nil; isHolding = false
    }

    /// Drag a photo out of Phota and into anything else.
    override func mouseDragged(with event: NSEvent) {
        let p = place(event)
        if isHolding { NSCursor.closedHand.set(); return stage.drag(to: p) }
        if stage.preview.isZoomed { stage.scroll(event.deltaX, event.deltaY, ended: false, momentum: false); pressed = nil; return }
        guard let from = pressed, hypot(p.x - from.x, p.y - from.y) > 5 else { return }
        // A card on the frog's paper is the file itself.
        if let path = stage.file(at: from) {
            pressed = nil
            let drag = NSDraggingItem(pasteboardWriter: NSURL(fileURLWithPath: path))
            drag.setDraggingFrame(CGRect(x: p.x - 32, y: p.y - 32, width: 64, height: 64), contents: NSWorkspace.shared.icon(forFile: path))
            beginDraggingSession(with: [drag], event: event, source: self)
            return
        }
        guard let item = stage.current, let path = item.path else { return }
        pressed = nil
        let drag = NSDraggingItem(pasteboardWriter: NSURL(fileURLWithPath: path)), side = 96.0, shape = Double(item.aspect)
        let size = shape > 1 ? CGSize(width: side, height: side / shape) : CGSize(width: side * shape, height: side)
        let image = Decode.image(item, longest: 192, photos: stage.library.photos).map { NSImage(cgImage: $0, size: size) }
        drag.setDraggingFrame(CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height), contents: image)
        beginDraggingSession(with: [drag], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    override func scrollWheel(with event: NSEvent) {
        touch()
        let k = event.hasPreciseScrollingDeltas ? 1.0 : 14.0
        if stage.scene == .menu { return stage.turnVolume(event.scrollingDeltaY * k * (event.isDirectionInvertedFromDevice ? -1 : 1)) }
        stage.scroll(event.scrollingDeltaX * k, event.scrollingDeltaY * k, ended: event.phase.contains(.ended) || event.phase.contains(.cancelled) || event.phase.isEmpty, momentum: !event.momentumPhase.isEmpty)
    }

    override func magnify(with event: NSEvent) { stage.pinch(1 + event.magnification, at: place(event), ended: event.phase.contains(.ended) || event.phase.contains(.cancelled)) }

    // MARK: Food for the frog

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { sender.draggingSource as AnyObject? === self ? [] : .copy }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool { touch(); return eat(sender.draggingPasteboard) }

    private func eat(_ board: NSPasteboard) -> Bool {
        let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        stage.feed(urls.map(\.path))
        return !urls.isEmpty
    }

    @objc func paste(_ sender: Any?) {
        touch()
        if eat(.general) { return }
        if let text = NSPasteboard.general.string(forType: .string)?.split(whereSeparator: \.isNewline).joined(separator: " "), !text.isEmpty { stage.paste(String(text.prefix(4000))) }
    }

    @objc func openNotebook(_ sender: Any?) { touch(); stage.showBook() }
    @objc func openTricks(_ sender: Any?) { touch(); stage.showTricks() }
    @objc func checkForUpdates(_ sender: Any?) { touch(); stage.askUpdate() }
    @objc func focusNow(_ sender: Any?) { touch(); if stage.focus.isOn { stage.endFocus() } else { stage.startFocus(25) } }
    @objc func cleanUp(_ sender: Any?) { touch(); stage.tidyPhotos() }
    @objc func memories(_ sender: Any?) { touch(); stage.showMemory() }
    @objc func makePixels(_ sender: Any?) { touch(); stage.pixelate() }
    @objc func openSettings(_ sender: Any?) { touch(); stage.showSettings() }
    @objc func watchMe(_ sender: Any?) { touch(); stage.teach("") }
    @objc func setUp(_ sender: Any?) { touch(); stage.startSetup() }
    @objc func newTalk(_ sender: Any?) { touch(); stage.froggy.forgetTalk(); if stage.scene == .talk { stage.leaveTalk() } }

    /// From the menu bar, when Phota is what you're looking at.
    func openSettingsIfFree() { if [.menu, .songs, .talk, .wall].contains(stage.scene), stage.preview.item == nil { openSettings(nil) } else { NSSound.beep() } }

    // MARK: The keyboard

    override func keyDown(with event: NSEvent) {
        touch()
        if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.control) { return super.keyDown(with: event) }
        if stage.key(event.keyCode, event.characters ?? "", shift: event.modifierFlags.contains(.shift), again: event.isARepeat) {
            if stage.pointer == nil { NSCursor.setHiddenUntilMouseMoves(true) }
            return
        }
        if event.keyCode == 53, let window, window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
    }

    override func keyUp(with event: NSEvent) { stage.keyUp(event.keyCode, event.characters ?? "") }

    @objc func bigger(_ sender: Any?) { stage.bigger(1.5) }
    @objc func smaller(_ sender: Any?) { stage.bigger(1 / 1.5) }
    @objc func showEverything(_ sender: Any?) { stage.showEverything() }
    @objc func reveal(_ sender: Any?) { stage.reveal() }
    @objc func toggleSound(_ sender: Any?) { stage.sounds.isOn.toggle() }
    @objc func putBack(_ sender: Any?) { stage.putBack() }
    @objc func playPause(_ sender: Any?) { touch(); stage.press(.play) }
    @objc func nextSong(_ sender: Any?) { touch(); stage.press(.next) }
    @objc func previousSong(_ sender: Any?) { touch(); stage.press(.back) }
    @objc func louder(_ sender: Any?) { touch(); stage.setVolume(by: 10) }
    @objc func softer(_ sender: Any?) { touch(); stage.setVolume(by: -10) }
    @objc func findSong(_ sender: Any?) { touch(); stage.ask("play ") }
    @objc func openElsewhere(_ sender: Any?) { if let path = stage.current?.path { NSWorkspace.shared.open(URL(filePath: path)) } }
    @objc func copy(_ sender: Any?) {
        guard let path = stage.printFile() ?? stage.current?.path else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSURL(fileURLWithPath: path)])
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(reveal(_:)), #selector(openElsewhere(_:)), #selector(copy(_:)): stage.current?.path != nil
        case #selector(openNotebook(_:)), #selector(openTricks(_:)), #selector(openSettings(_:)), #selector(watchMe(_:)), #selector(paste(_:)): [.menu, .songs, .talk, .wall].contains(stage.scene) && stage.preview.item == nil
        case #selector(checkForUpdates(_:)), #selector(cleanUp(_:)), #selector(memories(_:)): [.menu, .songs, .talk, .wall].contains(stage.scene)
        case #selector(focusNow(_:)): { item.title = stage.focus.isOn ? "Stop Focusing" : "Focus for 25 Minutes"; return [.menu, .songs, .talk, .wall].contains(stage.scene) }()
        case #selector(makePixels(_:)): stage.preview.item != nil && !stage.preview.isMovie
        case #selector(newTalk(_:)): stage.froggy.notebook.hasYes
        case #selector(setUp(_:)): [.menu, .songs, .talk, .wall, .home, .nothing].contains(stage.scene)
        case #selector(putBack(_:)): stage.scene == .menu && stage.desk.isChanged
        case #selector(playPause(_:)): { item.title = stage.box.isPlaying ? "Pause" : "Play"; return stage.box.isThere }()
        case #selector(nextSong(_:)), #selector(previousSong(_:)), #selector(louder(_:)), #selector(softer(_:)): stage.box.isThere
        case #selector(findSong(_:)): stage.box.isThere && (stage.scene == .menu || stage.scene == .songs || (stage.scene == .wall && stage.preview.item == nil))
        case #selector(toggleSound(_:)): { item.state = stage.sounds.isOn ? .on : .off; return true }()
        case #selector(bigger(_:)), #selector(smaller(_:)), #selector(showEverything(_:)): stage.scene == .wall
        default: true
        }
    }
}
