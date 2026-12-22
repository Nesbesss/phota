import AppKit

/// Whether you're at your Mac: the screen is on, it isn't locked, and you touched something not too long ago.
final class Presence {
    private var isLocked = false, isDark = false
    /// You're back, or the Mac woke up.
    var onBack: () -> Void = {}
    #if DEBUG
    /// In a test you're there, unless it says you're not.
    var pretend: Bool? = UserDefaults.standard.string(forKey: "home") != nil || UserDefaults.standard.string(forKey: "film") != nil ? !UserDefaults.standard.bool(forKey: "gone") : nil { didSet { if pretend == true { onBack() } } }
    #endif

    init() {
        func hear(_ center: NotificationCenter, _ name: String, _ what: @escaping @MainActor (Presence) -> Void) {
            center.addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { if let self { what(self) } } }
        }
        let mac = DistributedNotificationCenter.default(), space = NSWorkspace.shared.notificationCenter
        hear(mac, "com.apple.screenIsLocked") { $0.isLocked = true }
        hear(mac, "com.apple.screenIsUnlocked") { $0.isLocked = false; $0.onBack() }
        hear(space, NSWorkspace.screensDidSleepNotification.rawValue) { $0.isDark = true }
        hear(space, NSWorkspace.screensDidWakeNotification.rawValue) { $0.isDark = false; $0.onBack() }
        hear(space, NSWorkspace.sessionDidResignActiveNotification.rawValue) { $0.isLocked = true }
        hear(space, NSWorkspace.sessionDidBecomeActiveNotification.rawValue) { $0.isLocked = false; $0.onBack() }
        hear(space, NSWorkspace.didWakeNotification.rawValue) { $0.onBack() }
    }

    /// The seconds since you touched the keyboard or the mouse. It doesn't know what you did, only when.
    private var quiet: Double { CGEventType(rawValue: ~0).map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) } ?? 0 }

    var isHere: Bool {
        #if DEBUG
        if let pretend { return pretend }
        #endif
        return !isLocked && !isDark && quiet < 120
    }
}
