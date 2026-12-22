import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum Input {
    private static let source = CGEventSource(stateID: .privateState)
    private static let lock = NSLock()
    private static var held: [CGEvent] = []
    private static var layout: [Character: (code: CGKeyCode, shift: Bool)] = [:]

    /// Must run on the main thread. Text Input Sources asserts it.
    static func loadLayout() {
        guard let src = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        data.withUnsafeBytes { p in
            let keys = p.bindMemory(to: UCKeyboardLayout.self).baseAddress!
            for shift in [false, true] {
                for code in 0..<UInt16(51) {
                    var dead: UInt32 = 0, chars = [UniChar](repeating: 0, count: 4), n = 0
                    let mods: UInt32 = shift ? UInt32(shiftKey >> 8) & 0xFF : 0
                    guard UCKeyTranslate(keys, code, UInt16(kUCKeyActionDown), mods, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &n, &chars) == noErr, n == 1,
                          let u = Unicode.Scalar(chars[0]) else { continue }
                    let c = Character(u)
                    if layout[c] == nil { layout[c] = (CGKeyCode(code), shift) }
                }
            }
        }
    }

    private static let named: [String: Int] = [
        "backspace": kVK_Delete, "back": kVK_Delete, "tab": kVK_Tab, "enter": kVK_Return, "return": kVK_Return, "esc": kVK_Escape, "escape": kVK_Escape,
        "space": kVK_Space, "pageup": kVK_PageUp, "pgup": kVK_PageUp, "pagedown": kVK_PageDown, "pgdn": kVK_PageDown, "end": kVK_End, "home": kVK_Home,
        "arrowleft": kVK_LeftArrow, "left": kVK_LeftArrow, "arrowup": kVK_UpArrow, "up": kVK_UpArrow, "arrowright": kVK_RightArrow, "right": kVK_RightArrow,
        "arrowdown": kVK_DownArrow, "down": kVK_DownArrow, "delete": kVK_ForwardDelete, "del": kVK_ForwardDelete, "insert": kVK_Help, "ins": kVK_Help,
        "multiply": kVK_ANSI_KeypadMultiply, "add": kVK_ANSI_KeypadPlus, "subtract": kVK_ANSI_KeypadMinus, "decimal": kVK_ANSI_KeypadDecimal, "divide": kVK_ANSI_KeypadDivide,
        "f1": kVK_F1, "f2": kVK_F2, "f3": kVK_F3, "f4": kVK_F4, "f5": kVK_F5, "f6": kVK_F6, "f7": kVK_F7, "f8": kVK_F8, "f9": kVK_F9, "f10": kVK_F10,
        "f11": kVK_F11, "f12": kVK_F12, "f13": kVK_F13, "f14": kVK_F14, "f15": kVK_F15, "f16": kVK_F16, "f17": kVK_F17, "f18": kVK_F18, "f19": kVK_F19, "f20": kVK_F20]
    private static let numpad = [kVK_ANSI_Keypad0, kVK_ANSI_Keypad1, kVK_ANSI_Keypad2, kVK_ANSI_Keypad3, kVK_ANSI_Keypad4, kVK_ANSI_Keypad5, kVK_ANSI_Keypad6, kVK_ANSI_Keypad7, kVK_ANSI_Keypad8, kVK_ANSI_Keypad9]
    private static let symbols: [String: Character] = ["semicolon": ";", "plus": "=", "equal": "=", "comma": ",", "minus": "-", "period": ".", "slash": "/",
        "backtick": "`", "openbracket": "[", "backslash": "\\", "closebracket": "]", "quote": "'"]

    static func modifiers(_ parts: [String]) throws -> CGEventFlags {
        var f: CGEventFlags = []
        for p in parts {
            switch p {
            case "cmd", "command", "meta": f.insert(.maskCommand)
            case "ctrl", "control": f.insert(.maskControl)
            case "alt", "option", "opt": f.insert(.maskAlternate)
            case "shift": f.insert(.maskShift)
            default: throw Failure("Expected cmd, ctrl, alt or shift, got \(p)")
            }
        }
        return f
    }

    static func chord(_ spec: String) throws -> (CGKeyCode, CGEventFlags) {
        var parts = spec.lowercased().components(separatedBy: "+")
        let key = parts.removeLast()
        var flags = try modifiers(parts)
        if let c = named[key] {
            if ["arrow", "left", "righ", "up", "down"].contains(where: key.hasPrefix) { flags.formUnion([.maskNumericPad, .maskSecondaryFn]) }
            return (CGKeyCode(c), flags)
        }
        if key.hasPrefix("numpad"), let d = Int(key.dropFirst(6)), d < 10 { return (CGKeyCode(numpad[d]), flags) }
        if let ch = symbols[key] ?? (key.count == 1 ? key.first : nil), let hit = layout[ch] {
            if hit.shift { flags.insert(.maskShift) }
            return (hit.code, flags)
        }
        throw Failure("Unknown final key '\(key)'. Use text for literal characters.")
    }

    private static func post(_ e: CGEvent) {
        e.setIntegerValueField(.eventSourceUserData, value: Session.marker)
        e.post(tap: .cghidEventTap)
        lastPost = nowMs()
    }

    /// Events pass through the window server, accessibility calls go straight to the
    /// app. Without this pause a call can overtake the click before it.
    private static var lastPost = 0.0
    static func arrived() throws {
        let left = lastPost + 30 - nowMs()
        if left > 0 { try Session.pause(left) }
    }

    /// Runs once, before the first event that can change anything.
    private static func dispatch() throws { try Session.check(); Session.noteDispatch() }

    static func releaseHeld() {
        lock.lock(); let pending = held; held = []; lock.unlock()
        for e in pending.reversed() { post(e) }
    }
    private static func gesture(_ down: CGEvent, _ up: CGEvent, during: (() throws -> Void)? = nil) throws {
        lock.lock(); held.append(up); lock.unlock()
        post(down)
        var problem: Error?
        do { try during?() } catch { problem = error }
        releaseHeld()
        if let problem { throw problem }
    }

    static func key(_ spec: String, hold: Int, guarded: () throws -> Void) throws {
        let (code, flags) = try chord(spec)
        guard let d = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
              let u = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else { throw Failure("Could not create a key event.") }
        d.flags = flags; u.flags = flags
        try guarded()
        try dispatch()
        try gesture(d, u) { if hold > 0 { try Session.pause(Double(hold)) } }
    }

    static func text(_ s: String, guarded: () throws -> Void) throws {
        if s.unicodeScalars.contains(where: { $0.value < 32 || (127...159).contains($0.value) }) { throw Failure("Use key for Enter, Tab and other controls") }
        try guarded()
        try dispatch()
        var n = 0
        for c in s {
            let units = Array(String(c).utf16)
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { throw Failure("Could not create a key event.") }
                e.flags = []
                e.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                post(e)
            }
            n += 1
            // Stop mid-text the moment focus moves elsewhere.
            if n % 8 == 0 { try Session.pause(1); if n % 32 == 0 { try guarded() } }
        }
    }

    static func location() -> CGPoint { CGEvent(source: nil)?.location ?? .zero }

    static func move(_ p: CGPoint, drag: CGMouseButton? = nil) throws {
        guard Displays.list().contains(where: { $0.bounds.contains(p) }) else { throw Failure("Offscreen point (\(Int(p.x)), \(Int(p.y)))") }
        if Overlay.isStop(p) { throw Failure("Point intersects a Stop button") }
        let type: CGEventType = drag == nil ? .mouseMoved : drag == .left ? .leftMouseDragged : drag == .right ? .rightMouseDragged : .otherMouseDragged
        let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: drag ?? .left)!
        e.flags = []
        post(e)
        Overlay.moved(p)
    }
    static func verify(_ p: CGPoint) throws {
        for i in 0..<40 {
            let c = location()
            if abs(c.x - p.x) < 1.5, abs(c.y - p.y) < 1.5 { return }
            if i < 39 { try Session.pause(i < 10 ? 0.5 : 2) }
        }
        throw Failure("Pointer moved or was blocked. Inspect the target before retrying.")
    }

    static func button(_ a: Map) throws -> CGMouseButton {
        switch a.str("button", "left") {
        case "left": return .left
        case "right": return .right
        case "middle": return .center
        default: throw Failure("Expected left, right or middle button")
        }
    }
    static func types(_ b: CGMouseButton) -> (CGEventType, CGEventType) {
        b == .left ? (.leftMouseDown, .leftMouseUp) : b == .right ? (.rightMouseDown, .rightMouseUp) : (.otherMouseDown, .otherMouseUp)
    }

    static func click(_ p: CGPoint, _ a: Map, beforePress: () throws -> Void) throws {
        let b = try button(a), t = types(b), count = a.num("count", 1), hold = a.num("hold", 0)
        let flags = try modifiers(a.str("modifiers", "").lowercased().split(separator: "+").map(String.init))
        try move(p); try verify(p)
        for i in 1...max(1, count) {
            try beforePress()
            let d = CGEvent(mouseEventSource: source, mouseType: t.0, mouseCursorPosition: p, mouseButton: b)!
            let u = CGEvent(mouseEventSource: source, mouseType: t.1, mouseCursorPosition: p, mouseButton: b)!
            for e in [d, u] { e.flags = flags; e.setIntegerValueField(.mouseEventClickState, value: Int64(i)) }
            try dispatch()
            try gesture(d, u) { if hold > 0 { try Session.pause(Double(hold)) } }
            Overlay.clicked(p)
        }
    }

    static func drag(_ p: CGPoint, _ q: CGPoint, _ a: Map, guarded: () throws -> Void) throws {
        let b = try button(a), t = types(b), ms = Double(a.num("ms", 200))
        guard Displays.list().contains(where: { $0.bounds.contains(q) }) else { throw Failure("Offscreen drag target.") }
        try move(p); try verify(p); try guarded()
        let d = CGEvent(mouseEventSource: source, mouseType: t.0, mouseCursorPosition: p, mouseButton: b)!
        let u = CGEvent(mouseEventSource: source, mouseType: t.1, mouseCursorPosition: q, mouseButton: b)!
        try dispatch()
        try gesture(d, u) {
            let steps = max(1, Int(ms / 8)), start = nowMs()
            for i in 1...steps {
                try Session.pause(max(0.2, start + ms * Double(i) / Double(steps) - nowMs()))
                let f = CGFloat(i) / CGFloat(steps)
                try move(CGPoint(x: p.x + (q.x - p.x) * f, y: p.y + (q.y - p.y) * f), drag: b)
            }
            try verify(q)
        }
    }

    static func moveBy(_ dx: Int, _ dy: Int) throws {
        let c = location()
        let e = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: c.x + CGFloat(dx), y: c.y + CGFloat(dy)), mouseButton: .left)!
        e.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx)); e.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy))
        try dispatch(); post(e)
    }

    /// One tick is about 100 points, as one wheel notch is in a Windows browser.
    static func scroll(_ p: CGPoint, dx: Int, dy: Int, flags: CGEventFlags) throws {
        try move(p); try verify(p); try dispatch()
        var left = (x: dx * 100, y: dy * 100)
        while left.x != 0 || left.y != 0 {
            let sx = max(-600, min(600, left.x)), sy = max(-600, min(600, left.y))
            left = (left.x - sx, left.y - sy)
            let e = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: Int32(-sy), wheel2: Int32(-sx), wheel3: 0)!
            e.location = p; e.flags = flags
            post(e)
            if left.x != 0 || left.y != 0 { try Session.pause(4) }
        }
    }
}
