import AppKit
import Carbon.HIToolbox

/// Types for you, in whatever app you're in. macOS wants your ok for that once, under Accessibility.
enum Typist {
    private static var last: (at: Date, app: pid_t)?

    static var mayType: Bool {
        #if DEBUG
        if let answer = UserDefaults.standard.string(forKey: "types") { return answer != "no" }
        // A test copy never types on a real screen.
        if UserDefaults.standard.string(forKey: "home") != nil { return false }
        #endif
        return AXIsProcessTrusted()
    }

    /// macOS shows its own question, with a button that brings you to the right page.
    static func ask() {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "home") != nil { return }
        #endif
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// The box your cursor is in hides what you type. Passwords aren't for talking.
    static var isSecret: Bool {
        guard AXIsProcessTrusted(), let box = focused else { return false }
        return Look.text(box, kAXSubroleAttribute) == kAXSecureTextFieldSubrole
    }

    static var focused: AXUIElement? {
        var found: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute as CFString, &found) == .success, let found, CFGetTypeID(found) == AXUIElementGetTypeID() else { return nil }
        return (found as! AXUIElement)
    }

    static func type(_ words: String) async {
        guard !words.isEmpty else { return }
        #if DEBUG
        // Tests write it down instead, or type in the one app that's made for it.
        var pid: pid_t?
        if let to = UserDefaults.standard.string(forKey: "types") {
            guard let n = pid_t(to) else { try? words.write(toFile: to, atomically: true, encoding: .utf8); return }
            pid = n
        }
        #else
        let pid: pid_t? = nil
        #endif
        let app = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        // Right after the last sentence, in the same place? Then there should be a space in between.
        var words = words
        if let last, last.app == app, words.first?.isLetter ?? false {
            let since = Date.now.timeIntervalSince(last.at)
            if since < 60, [CGEventType.keyDown, .leftMouseDown, .rightMouseDown].allSatisfy({ CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) > since - 0.3 }) { words = " " + words }
        }
        let text = words
        await Task.detached(priority: .userInitiated) {
            let source = CGEventSource(stateID: .privateState)
            func press(_ code: CGKeyCode, _ text: [UInt16]?, _ flags: CGEventFlags) {
                for down in [true, false] {
                    guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
                    e.flags = flags
                    if let text { e.keyboardSetUnicodeString(stringLength: text.count, unicodeString: text) }
                    if let pid { e.postToPid(pid) } else { e.post(tap: .cghidEventTap) }
                }
            }
            for (n, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                // In a chat, return would send it. With shift it's only a new line.
                if n > 0 { press(CGKeyCode(kVK_Return), nil, .maskShift); try? await Task.sleep(for: .milliseconds(12)) }
                for part in pieces(String(line)) { press(0, part, []); try? await Task.sleep(for: .milliseconds(6)) }
            }
        }.value
        last = (.now, app)
    }

    /// macOS takes at most 20 at a time. Letters that belong together stay together.
    nonisolated static func pieces(_ s: String) -> [[UInt16]] {
        var out: [[UInt16]] = [], now: [UInt16] = []
        for c in s { let u = Array(String(c).utf16); if now.count + u.count > 20, !now.isEmpty { out.append(now); now = [] }; now += u }
        return now.isEmpty ? out : out + [now]
    }
}
