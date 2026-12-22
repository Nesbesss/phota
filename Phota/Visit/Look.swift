import AppKit
import ScreenCaptureKit

/// What you have in front of you. It only looks when you ask about it.
enum Look {
    struct App { var name: String, pid: pid_t }

    /// The app you're in, if it isn't Phota itself.
    static var app: App? {
        #if DEBUG
        if let name = UserDefaults.standard.string(forKey: "in") { return App(name: name, pid: 0) }
        #endif
        guard let a = NSWorkspace.shared.frontmostApplication, a.processIdentifier != ProcessInfo.processInfo.processIdentifier, let name = a.localizedName else { return nil }
        return App(name: name, pid: a.processIdentifier)
    }

    static var mayLook: Bool {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "looks") != nil { return true }
        if UserDefaults.standard.string(forKey: "home") != nil { return false }
        #endif
        return CGPreflightScreenCaptureAccess()
    }

    static func ask() {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "home") != nil { return }
        #endif
        CGRequestScreenCaptureAccess()
    }

    /// A picture of the screen, without the frog on it. Big enough to read, and not bigger.
    static func picture(of display: CGDirectDisplayID) async -> Data? {
        #if DEBUG
        if let path = UserDefaults.standard.string(forKey: "looks") { return try? Data(contentsOf: URL(filePath: path)) }
        #endif
        guard let all = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true), let screen = all.displays.first(where: { $0.displayID == display }) ?? all.displays.first else { return nil }
        let me = all.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: screen, excludingApplications: me, exceptingWindows: []), setup = SCStreamConfiguration()
        let k = min(2, 1568 / Double(max(screen.width, screen.height)))
        setup.width = Int(Double(screen.width) * k); setup.height = Int(Double(screen.height) * k)
        setup.showsCursor = true
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: setup) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.82])
    }

    /// The name of the window, and what you selected in it. Only if macOS lets Phota see that.
    static func details(_ app: App) -> (window: String, selected: String) {
        guard app.pid > 0, AXIsProcessTrusted() else { return ("", "") }
        let a = AXUIElementCreateApplication(app.pid)
        AXUIElementSetMessagingTimeout(a, 0.6)
        func inside(_ name: String) -> AXUIElement? {
            var v: CFTypeRef?
            guard AXUIElementCopyAttributeValue(a, name as CFString, &v) == .success, let v, CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
            return (v as! AXUIElement)
        }
        let window = inside(kAXFocusedWindowAttribute).flatMap { text($0, kAXTitleAttribute) } ?? ""
        guard let box = inside(kAXFocusedUIElementAttribute), text(box, kAXSubroleAttribute) != kAXSecureTextFieldSubrole else { return (window, "") }
        return (window, String((text(box, kAXSelectedTextAttribute) ?? "").prefix(12_000)))
    }

    static func text(_ e: AXUIElement, _ name: String) -> String? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v as? String : nil
    }
}
