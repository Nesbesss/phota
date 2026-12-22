import AppKit
import ServiceManagement

/// Whether the frog comes along when your Mac starts.
enum Login {
    static var isOn: Bool {
        get {
            #if DEBUG
            if UserDefaults.standard.string(forKey: "home") != nil || UserDefaults.standard.string(forKey: "film") != nil { return UserDefaults.standard.bool(forKey: "login") }
            #endif
            return SMAppService.mainApp.status == .enabled
        }
        set {
            #if DEBUG
            if UserDefaults.standard.string(forKey: "home") != nil || UserDefaults.standard.string(forKey: "film") != nil { return }
            #endif
            if newValue { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
        }
    }

    /// The Mac started it, and not you. Then only the frog comes, without the window.
    static var isWhy: Bool {
        if let e = NSAppleEventManager.shared().currentAppleEvent, e.eventID == kAEOpenApplication, e.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem { return true }
        return isOn && ProcessInfo.processInfo.systemUptime < 150
    }
}
